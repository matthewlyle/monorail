//! The engine every Monorail app shares. An app sends one JSON request and gets one JSON reply:
//! `{"ok": …}` or `{"error": "…"}`. Calls block, so apps make them off the main thread.
mod album;
mod artist;
pub mod colour;
mod desk;
mod feed;
mod genre;
pub mod home;
mod journal;
mod keep;
mod likes;
mod line;
mod marks;
mod libraries;
mod lists;
mod live;
mod playlists;
pub mod plex;
mod radio;
mod search;
mod similar;
mod sonos;

use artist::{Facts, Person};
use colour::Palette;
use home::{Aired, Heard};
pub use libraries::App;
use plex::{Client, Item, Play, Result, Server};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::{HashMap, HashSet}, ffi::{CStr, CString, c_char}, fs, path::{Path, PathBuf}, sync::{atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering}, Arc, Condvar, Mutex, MutexGuard, RwLock}, thread, time::{Duration, SystemTime, UNIX_EPOCH}};

/// The size a grid cover is stored at. Colours are always worked out from this copy.
const SMALL: u32 = 320;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Album {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub year: Option<u32>,
    pub added: u64,
    pub played: Option<u64>,
    pub thumb: Option<String>,
    #[serde(default)]
    pub letter: String,
    #[serde(default)]
    pub genres: Vec<String>,
    #[serde(default)]
    pub lossless: bool,
    /// The day it came out, in words.
    #[serde(default)]
    pub released: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Track {
    pub id: String,
    #[serde(default)]
    pub album: String,
    pub title: String,
    /// On a record, only when it isn't the record's artist. In a playlist, always.
    pub artist: Option<String>,
    pub disc: i64,
    pub number: i64,
    pub ms: u64,
    pub part: String,
    #[serde(default)]
    pub played: Option<u64>,
    #[serde(default)]
    pub plays: u32,
    /// How many people have listened to it, from Last.fm.
    #[serde(default)]
    pub fans: u64,
    /// How much a second of its own file takes, and all of it.
    #[serde(default)]
    pub kbps: Option<u32>,
    #[serde(default)]
    pub bytes: Option<u64>,
}

fn file(media: Vec<plex::Media>) -> Option<(String, Option<u32>, Option<u64>)> {
    media.into_iter().flat_map(|m| m.parts.into_iter().map(move |p| (p.key, m.bitrate, p.size))).find(|p| !p.0.is_empty())
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Playlist {
    pub id: String,
    pub title: String,
    pub played: Option<u64>,
    #[serde(default)]
    pub added: u64,
    /// Its songs are chosen by rules in Plex, so it can't be changed here.
    #[serde(default)]
    pub smart: bool,
    /// When you last changed it in this app.
    #[serde(default)]
    pub touched: Option<u64>,
    pub tracks: Vec<Track>,
}
impl Playlist { fn yours(&self) -> bool { !self.smart && self.id != likes::ID } }

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Collection {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub added: u64,
    pub albums: Vec<String>,
}

#[derive(Default, Serialize, Deserialize)]
pub(crate) struct Library {
    server: String,
    albums: Vec<Album>,
    tracks: HashMap<String, Vec<Track>>,
    #[serde(default)]
    playlists: Vec<Playlist>,
    #[serde(default)]
    collections: Vec<Collection>,
    #[serde(default)]
    artists: Vec<Person>,
    /// Songs you like, and when you did. 0 is a date nobody knows.
    #[serde(default)]
    liked: HashMap<String, u64>,
}

#[derive(Default, Serialize, Deserialize)]
struct Palettes {
    version: u32,
    all: HashMap<String, Palette>,
}

/// Plex wants apps like this one to keep Plex Pass features for people who have it. Until Plex has answered, nobody does.
#[derive(Clone, Copy, Default, Serialize, Deserialize)]
struct Perks {
    pass: bool,
    sync: bool,
}
impl Perks { fn downloads(self) -> bool { self.pass && self.sync } }

pub struct Engine {
    dir: PathBuf,
    client: Client,
    speakers: Arc<sonos::Speakers>,
    server: Arc<RwLock<Option<Server>>>,
    feeds: feed::Feeds,
    library: RwLock<Library>,
    /// Made when it's first needed, because a large library's takes a while. Locked after the library.
    index: RwLock<Option<search::Index>>,
    palettes: RwLock<Palettes>,
    /// Colours that aren't saved yet.
    unsaved: AtomicUsize,
    /// Covers that can't be had, so they aren't asked for again and again.
    hopeless: Mutex<HashSet<String>>,
    preparing: Mutex<()>,
    line: line::Line,
    /// Pictures on their way, so two places that want the same one don't both fetch it.
    coming: (Mutex<HashSet<PathBuf>>, Condvar),
    heard: RwLock<HashMap<String, Heard>>,
    aired: RwLock<HashMap<String, Aired>>,
    /// Plays the server hasn't been told about, oldest first.
    plays: Mutex<Vec<Play>>,
    reporting: Mutex<()>,
    /// Locked before the library, by whatever changes both.
    likes: Mutex<Vec<likes::Like>>,
    rating: Mutex<()>,
    /// Locked before everything else, by whatever changes a playlist on the server.
    editing: Mutex<()>,
    edits: AtomicU64,
    live: Arc<live::Live>,
    learning: Mutex<()>,
    /// Set when the library has just been fetched, so opening it doesn't fetch it again.
    fresh: AtomicBool,
    /// Its playlists and collections are still to come. Locked while they're being read.
    lists_due: Mutex<bool>,
    /// Goes up when nobody waits for the library any more.
    turn: AtomicU64,
    reached: AtomicU32,
    desk: Mutex<desk::Desk>,
    keep: Mutex<keep::Keep>,
    perks: Mutex<Perks>,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Request {
    Pin { #[serde(default)] platform: Option<String> },
    PinToken { id: u64, code: String },
    /// Finds the server again. The reply has its credential, for the app to keep in the Keychain.
    UseServer { server: Server },
    /// Moves to the best address from here. The reply is the server, to keep.
    Locate { account: String },
    /// Every music library the account can reach. Without `ask` it's what was there last time.
    Libraries { account: String, ask: bool },
    /// Gets another library ready while this one stays in use. The reply is its server, to keep once it's open.
    PrepareLibrary { account: String, server: String, section: String },
    /// The covers Home would show first in a library that isn't open, the first one on top. Without `ask` it's what was there last time.
    Pile { server: String, section: String, ask: bool },
    PileCover { server: String, section: String, thumb: String },
    /// Every picture on Home as it opens, for a library that's ready to open, the nearest first. `rows` are the lists it has under its own two, and `across` is how many fit beside each other.
    HomeCovers { server: String, section: String, rows: Vec<String>, across: usize },
    /// One of them. A cover brings its colours.
    HomeCover { server: String, section: String, thumb: String, photo: bool },
    Progress,
    StopPreparing,
    OpenLibrary { server: String, section: String },
    Forget { #[serde(default)] account: Option<String> },
    Library,
    Tracks { albums: Vec<String> },
    PlaylistTracks { id: String },
    Home { playing: Option<String> },
    /// With `radio`, a radio chose it, so its record isn't one to pick up again.
    Heard { album: String, track: String, #[serde(default)] from: f64, #[serde(default)] radio: bool },
    /// Enough of a song was heard to count. The server is told now, or as soon as it can be reached.
    /// `play` is the number `Playing` has for it, unless it was over before the app knew.
    Played { album: String, track: String, ms: u64, #[serde(default)] radio: bool, #[serde(default)] play: Option<i64> },
    /// What's playing, for the server's dashboard. The app says so whenever that changes, and every ten seconds or so.
    /// It answers at once, unless the app is `quitting`. The answer is whether the server has ended it, and then the app should pause.
    Playing { #[serde(default)] song: Option<live::Song>, #[serde(default)] quitting: bool },
    /// A song you like, or don't any more. It's saved here at once, and `SendLikes` tells the server.
    /// The reply is when you did, and Liked Songs as it is now, which is nothing without any.
    Like { track: String, on: bool },
    SendLikes,
    /// Changes a playlist, on the server and then here. The reply is how it is now, and how many songs were added.
    Playlist { #[serde(flatten)] act: playlists::Act },
    InPlaylists { tracks: Vec<String> },
    /// Songs to start a playlist with. Each page has others.
    Picks { page: usize },
    /// Songs to add, by their name, artist or album.
    FindSongs { text: String },
    Sync,
    Search { text: String, limit: usize },
    RadioStart { artist: String, #[serde(default)] only: Option<HashSet<String>> },
    /// An artist's page. Without `ask` it answers from what's saved, without the server.
    Artist { name: String, ask: bool },
    PrepareArtists,
    Picture { path: String, width: u32, height: u32 },
    Cover { album: String, size: u32 },
    Palettes,
    /// Home's covers and their colours, and `count` others.
    PrepareCovers { count: usize },
    /// The colours of these albums, worked out now if they have to be.
    Colours { albums: HashSet<String> },
    Stream { part: String },
    /// A song the server makes smaller as it sends it, from a given second. It's fetched into a file, whose place and number are the reply.
    /// Give it up with `FeedStop`, which deletes the file.
    Feed { track: String, at: f64, ms: u64 },
    /// How much of it is there.
    Fed { id: u64 },
    /// How many seconds of the playing song are here past where it is, and whether that's to its end. The app says so once a second while it plays.
    /// The answer is whether downloads should wait, so that the song goes first.
    Ahead { seconds: f64, whole: bool },
    /// The phone is on another network, or the server is somewhere else.
    FeedAgain,
    FeedStop { id: u64 },
    /// The Sonos rooms at home. The calls after it are about one of them.
    /// `at` is where the app has found speakers, for a phone, which isn't allowed to ask the whole network.
    Rooms { at: Option<Vec<String>> },
    /// `moving` when the song is still playing somewhere else and should come out in step with it.
    RoomPlay { room: String, song: sonos::Song, at: f64, #[serde(default)] moving: bool },
    /// Everything that follows, so the room can play on without the app. The answer is whether there's more to send.
    RoomFill { room: String, songs: Vec<sonos::Song> },
    RoomFind,
    RoomResume { room: String },
    RoomPause { room: String },
    RoomSeek { room: String, to: f64 },
    RoomLeave { room: String },
    RoomJoin { room: String, with: String },
    RoomPart { room: String, with: String },
    RoomHand { room: String, to: String },
    RoomState { room: String },
    RoomVolume { room: String },
    SetRoomVolume { room: String, to: u8 },
    /// Something was done to the queue. The reply is how it is now, and whether `queue_look` has something to find.
    Queue { #[serde(flatten)] act: desk::Act },
    /// Finds what follows. The reply is nothing when it isn't wanted any more.
    QueueLook,
    List { #[serde(flatten)] ask: lists::Ask },
    /// What's kept on this phone. The reply is how it is now, and the files to delete.
    Keep { #[serde(flatten)] act: keep::Act, #[serde(flatten)] here: keep::Here },
    /// Picks fifty songs of an artist's radio to keep, or others for one that's kept already. The reply is whether it did.
    KeepRadio { artist: String },
    /// Something about how playback went, for the log on this device.
    Log { #[serde(flatten)] entry: journal::Entry },
    /// All of it, to share. `about` is the device and the version, and `zone` how many seconds its clock is ahead of Greenwich.
    LogText { about: String, zone: i64 },
    /// What the account may do. Without `account` it's what Plex said last time.
    Perks { #[serde(default)] account: Option<String> },
}

fn nanos() -> u64 { SystemTime::now().duration_since(UNIX_EPOCH).map_or(1, |d| d.as_nanos() as u64) }

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

fn read<T: for<'a> Deserialize<'a>>(p: &Path) -> Option<T> {
    serde_json::from_slice(&fs::read(p).ok()?).ok()
}

/// Writes beside the file and swaps it in, so a crash never leaves half a file.
fn write(p: &Path, bytes: &[u8]) -> Result<()> {
    let t = p.with_extension(format!("{:?}.part", thread::current().id()));
    fs::write(&t, bytes).and_then(|()| fs::rename(&t, p)).map_err(|e| e.to_string())
}

fn picture_file(dir: &Path, path: &str, name: &str) -> PathBuf {
    dir.join("covers").join(format!("{}-{name}.jpg", path.chars().filter(|c| c.is_ascii_alphanumeric()).collect::<String>()))
}

fn save<T: Serialize>(p: &Path, v: &T) -> Result<()> {
    write(p, &serde_json::to_vec(v).map_err(|e| e.to_string())?)
}

fn shown(p: &Playlist) -> Value {
    let mut covers: Vec<&str> = Vec::new();
    for t in &p.tracks { if covers.len() < 4 && !covers.contains(&t.album.as_str()) { covers.push(&t.album) } }
    json!({ "id": p.id, "title": p.title, "count": p.tracks.len(), "covers": covers, "added": p.added, "played": p.played, "yours": p.yours() })
}

fn arrange(artists: Vec<Item>, albums: Vec<Item>, tracks: Vec<Item>) -> (Vec<Album>, HashMap<String, Vec<Track>>) {
    let order: HashMap<String, String> = artists.into_iter().map(|a| (a.rating_key, a.title_sort.unwrap_or(a.title).to_lowercase())).collect();
    let mut lossless: HashMap<String, bool> = HashMap::new();
    for t in &tracks {
        let ok = t.media.first().is_some_and(|m| ["flac", "alac", "wavpack", "ape", "tta"].contains(&m.codec.as_str()) || m.codec.starts_with("pcm"));
        *lossless.entry(t.parent_rating_key.clone()).or_insert(true) &= ok;
    }
    let mut keyed: Vec<_> = albums.into_iter().map(|a| {
        let sort = order.get(&a.parent_rating_key).cloned().unwrap_or_else(|| a.parent_title.to_lowercase());
        let date = a.originally_available_at.clone().unwrap_or_else(|| a.year.unwrap_or(9999).to_string());
        let letter = sort.chars().next().filter(|c| c.is_alphabetic()).map_or("#".into(), |c| c.to_uppercase().collect());
        ((sort, date, a.title.clone()), Album { genres: genre::all(a.genres.iter().map(|g| g.tag.as_str())), released: a.originally_available_at.as_deref().and_then(album::day), lossless: lossless.get(&a.rating_key).copied().unwrap_or(false), letter, id: a.rating_key, title: a.title, artist: a.parent_title, year: a.year, added: a.added_at, played: a.last_viewed_at, thumb: a.thumb })
    }).collect();
    keyed.sort_by(|a, b| a.0.cmp(&b.0));
    let mut by_album: HashMap<String, Vec<Track>> = HashMap::new();
    for t in tracks {
        let Some((part, kbps, bytes)) = file(t.media) else { continue };
        let album = t.parent_rating_key;
        by_album.entry(album.clone()).or_default().push(Track {
            id: t.rating_key, album, title: t.title, artist: t.original_title, disc: t.parent_index, number: t.index, ms: t.duration.unwrap_or(0), part, played: t.last_viewed_at, plays: t.view_count, fans: t.rating_count.as_u64().unwrap_or(0), kbps, bytes,
        });
    }
    for l in by_album.values_mut() {
        l.sort_by_key(|t| (t.disc, t.number));
    }
    (keyed.into_iter().map(|k| k.1).collect(), by_album)
}

/// The library as the apps see it, without its songs.
#[derive(Serialize)]
struct Shelves<'a> { albums: Vec<Shown<'a>>, playlists: Vec<Value>, collections: &'a [Collection], artists: Vec<Face<'a>>, liked: &'a HashMap<String, u64> }
#[derive(Serialize)]
struct Shown<'a> { id: &'a str, title: &'a str, artist: &'a str, year: Option<u32>, added: u64, played: Option<u64>, thumb: &'a Option<String>, tracks: usize, letter: &'a str, genres: &'a [String], released: &'a Option<String>, lossless: bool }
#[derive(Serialize)]
struct Face<'a> { name: &'a str, photo: &'a Option<String> }

impl Engine {
    fn new(dir: &Path, client: Client, speakers: Arc<sonos::Speakers>) -> Self {
        let _ = fs::create_dir_all(dir.join("covers"));
        // Both are large, and nothing shows until they're read.
        let (palettes, mut library) = thread::scope(|sc| {
            let p = sc.spawn(|| read::<Palettes>(&dir.join("palettes.json")).filter(|p| p.version == colour::VERSION));
            let l: Library = read(&dir.join("library.json")).unwrap_or_default();
            (p.join().unwrap().unwrap_or(Palettes { version: colour::VERSION, all: HashMap::new() }), l)
        });
        let likes: Vec<likes::Like> = read(&dir.join("likes.json")).unwrap_or_default();
        likes::over(&mut library, &likes);
        Engine {
            dir: dir.into(),
            index: RwLock::new(None),
            unsaved: AtomicUsize::new(0),
            hopeless: Mutex::default(),
            preparing: Mutex::new(()),
            line: Default::default(),
            coming: Default::default(),
            live: Arc::new(live::Live::new(client.clone())),
            client,
            speakers,
            server: Arc::default(),
            feeds: feed::Feeds::new(dir.join("feeds")),
            library: RwLock::new(library),
            palettes: RwLock::new(palettes),
            heard: RwLock::new(read(&dir.join("heard.json")).unwrap_or_default()),
            aired: RwLock::new(read(&dir.join("aired.json")).unwrap_or_default()),
            plays: Mutex::new(read(&dir.join("plays.json")).unwrap_or_default()),
            reporting: Mutex::new(()),
            likes: Mutex::new(likes),
            rating: Mutex::new(()),
            editing: Mutex::new(()),
            edits: AtomicU64::new(0),
            learning: Mutex::new(()),
            fresh: AtomicBool::new(false),
            lists_due: Mutex::new(false),
            turn: AtomicU64::new(0),
            reached: AtomicU32::new(0),
            desk: Mutex::new(desk::Desk::new()),
            keep: Mutex::default(),
            perks: Mutex::new(read(&dir.join("perks.json")).unwrap_or_default()),
        }
    }

    /// Megabytes for a large library, so it's written straight out.
    fn shelves(&self) -> Result<String> {
        let (l, heard) = (self.library.read().unwrap(), self.heard.read().unwrap());
        let albums = l.albums.iter().map(|a| Shown {
            id: &a.id, title: &a.title, artist: &a.artist, year: a.year, added: a.added, played: home::last_played(a, &heard), thumb: &a.thumb, tracks: l.tracks.get(&a.id).map_or(0, Vec::len),
            letter: &a.letter, genres: &a.genres, released: &a.released, lossless: a.lossless,
        }).collect();
        let artists = l.artists.iter().map(|p| Face { name: &p.name, photo: &p.photo }).collect();
        let s = Shelves { albums, playlists: l.playlists.iter().map(shown).collect(), collections: &l.collections, artists, liked: &l.liked };
        serde_json::to_string(&s).map_err(|e| e.to_string())
    }

    fn server(&self) -> Result<Server> {
        self.server.read().unwrap().clone().ok_or_else(|| "no-server".into())
    }

    fn air(&self, album: &str, at: u64) -> Result<()> {
        let l = self.library.read().unwrap();
        let mut aired = self.aired.write().unwrap();
        let before = l.albums.iter().find(|a| a.id == album).and_then(|a| home::chosen(a, &aired));
        aired.insert(album.into(), Aired { at, before });
        save(&self.dir.join("aired.json"), &*aired)
    }

    /// Tells the server about plays, one at a time and in order. The first that can't be sent keeps the rest waiting.
    fn report(&self) {
        let _one = self.reporting.lock().unwrap();
        let Ok(s) = self.server() else { return };
        loop {
            let Some(p) = self.plays.lock().unwrap().iter().find(|p| p.server == s.id).cloned() else { return };
            match self.client.played(&s, &p) {
                Ok(()) => {}
                // It never will be: the song has gone, or the server won't have it.
                Err(e) if e == "status 400" || e == "status 404" => {}
                Err(_) => return,
            }
            self.sent(&p);
        }
    }

    fn sent(&self, p: &Play) {
        let mut l = self.plays.lock().unwrap();
        if let Some(i) = l.iter().position(|x| x == p) { l.remove(i); }
        let _ = save(&self.dir.join("plays.json"), &*l);
    }

    fn like(&self, track: String, on: bool) -> Result<Value> {
        let mut likes = self.likes.lock().unwrap();
        let mut l = self.library.write().unwrap();
        let x = likes::Like { server: l.server.clone(), track, on, at: now(), sent: false };
        likes.retain(|o| o.track != x.track || o.server != x.server);
        likes.push(x.clone());
        save(&self.dir.join("likes.json"), &*likes)?;
        likes::over(&mut l, &[x.clone()]);
        if let Some(i) = &mut *self.index.write().unwrap() { likes::index(i, &l) }
        Ok(json!({ "at": on.then_some(x.at), "playlist": l.playlists.iter().find(|p| p.id == likes::ID).map(shown) }))
    }

    fn send_likes(&self) {
        let _one = self.rating.lock().unwrap();
        let Ok(s) = self.server() else { return };
        loop {
            let Some(x) = self.likes.lock().unwrap().iter().find(|x| x.server == s.id && !x.sent).cloned() else { return };
            let gone = match self.client.rate(&s, &x.track, x.on.then_some(likes::STARS)) {
                Ok(()) => false,
                // It never will be, so the next time the library is read, it's what the server says.
                Err(e) if ["status 400", "status 403", "status 404"].contains(&e.as_str()) => true,
                Err(_) => return,
            };
            let mut l = self.likes.lock().unwrap();
            if let Some(i) = l.iter().position(|o| *o == x) { if gone { l.remove(i); } else { l[i].sent = true } }
            let _ = save(&self.dir.join("likes.json"), &*l);
        }
    }

    /// Ask before reading the library: what's read is sure to know about these, but not about one sent while it's being read.
    fn sent_likes(&self) -> Vec<likes::Like> { self.likes.lock().unwrap().iter().filter(|x| x.sent).cloned().collect() }

    fn sync(&self) -> Result<()> {
        let turn = self.turn.load(Ordering::Relaxed);
        if self.fresh.swap(false, Ordering::Relaxed) { return self.fetch_lists(turn) }
        // First, so the library that comes back already knows about them.
        self.report();
        self.send_likes();
        if self.catch_up(turn)? { return Ok(()) }
        self.read_all(turn, true)
    }

    fn indexed(&self, l: &Library) {
        if self.index.read().unwrap().is_some() { return }
        self.index.write().unwrap().get_or_insert_with(|| search::Index::new(l));
    }
    /// Makes what search needs before anyone types.
    fn warm(&self) { self.indexed(&self.library.read().unwrap()) }

    fn wanted(&self, turn: u64) -> Result<()> {
        if self.turn.load(Ordering::Relaxed) != turn { return Err("stopped".into()) }
        self.server().map(drop)
    }

    /// Reads the whole library, or all but its playlists and collections, which `fetch_lists` brings.
    fn read_all(&self, turn: u64, lists: bool) -> Result<()> {
        let (begun, had) = (now(), self.sent_likes());
        let s = self.server()?;
        self.reached.store(0, Ordering::Relaxed);
        let wanted = |_, _| self.wanted(turn).is_ok();
        let (artists, albums, tracks) = thread::scope(|sc| {
            let a = sc.spawn(|| self.client.all(&s, 8, "titleSort", wanted));
            let t = sc.spawn(|| self.client.all(&s, 10, "id", |n, all| {
                self.reached.store(if all == 0 { 0 } else { (n * 1000 / all).min(1000) as u32 }, Ordering::Relaxed);
                wanted(n, all)
            }));
            (a.join().unwrap(), self.client.all(&s, 9, "titleSort", wanted), t.join().unwrap())
        });
        let ((artists, n8), (albums, n9), (tracks, n10)) = (artists?, albums?, tracks?);
        let marks = marks::Marks::new(begun, [(&artists, n8), (&albums, n9), (&tracks, n10)]);
        let people = artists.iter().map(|a| Person { id: a.rating_key.clone(), name: a.title.clone(), photo: a.thumb.clone(), art: a.art.clone() }).collect();
        // A server that doesn't say when leaves the date there was.
        let liked = {
            let old = self.library.read().unwrap();
            tracks.iter().filter(|t| t.user_rating.as_f64().is_some_and(|r| r >= likes::STARS))
                .map(|t| (t.rating_key.clone(), t.last_rated_at.as_u64().or_else(|| old.liked.get(&t.rating_key).copied()).unwrap_or(0))).collect()
        };
        let (albums, tracks) = arrange(artists, albums, tracks);
        let (playlists, collections, _still) = if lists { let (p, c, g) = self.settled_lists(&s, &albums, turn)?; (p, c, Some(g)) } else { (vec![], vec![], None) };
        let mut l = Library { server: s.id, albums, tracks, playlists, collections, artists: people, liked };
        // Signed out, or moved to another library, in the meantime.
        self.wanted(turn)?;
        // Without it, the next time reads everything too.
        let _ = fs::remove_file(self.dir.join(marks::FILE));
        save(&self.dir.join("library.json"), &l)?;
        save(&self.dir.join(marks::FILE), &marks)?;
        let mut index = search::Index::new(&l);
        let mut mine = self.likes.lock().unwrap();
        mine.retain(|x| !had.contains(x));
        let _ = save(&self.dir.join("likes.json"), &*mine);
        likes::over(&mut l, &mine);
        likes::index(&mut index, &l);
        let mut lib = self.library.write().unwrap();
        *lib = l;
        *self.index.write().unwrap() = Some(index);
        Ok(())
    }

    fn fetch_lists(&self, turn: u64) -> Result<()> {
        let mut due = self.lists_due.lock().unwrap();
        if !*due { return Ok(()) }
        let s = self.server()?;
        let albums = self.library.read().unwrap().albums.clone();
        let (playlists, collections, _still) = self.settled_lists(&s, &albums, turn)?;
        self.wanted(turn)?;
        let mine = self.likes.lock().unwrap();
        let mut l = self.library.write().unwrap();
        (l.playlists, l.collections) = (playlists, collections);
        save(&self.dir.join("library.json"), &*l)?;
        likes::over(&mut l, &mine);
        *self.index.write().unwrap() = Some(search::Index::new(&l));
        *due = false;
        Ok(())
    }

    /// No playlist changes until the guard is let go of.
    fn settled_lists(&self, s: &Server, albums: &[Album], turn: u64) -> Result<(Vec<Playlist>, Vec<Collection>, MutexGuard<'_, ()>)> {
        loop {
            let edits = self.edits.load(Ordering::SeqCst);
            let (playlists, collections) = self.lists(s, albums, turn)?;
            let g = self.editing.lock().unwrap();
            // A playlist changed while they were being read, so what was read may be from before.
            if edits == self.edits.load(Ordering::SeqCst) { return Ok((playlists, collections, g)) }
        }
    }

    fn lists(&self, s: &Server, albums: &[Album], turn: u64) -> Result<(Vec<Playlist>, Vec<Collection>)> {
        let known: HashSet<&str> = albums.iter().map(|a| a.id.as_str()).collect();
        let playlists = self.client.items(s, "/playlists?playlistType=audio")?;
        let collections = self.client.items(s, &format!("/library/sections/{}/collections", s.section))?;
        let paths: Vec<String> = playlists.iter().map(|p| format!("/playlists/{}/items", p.rating_key))
            .chain(collections.iter().map(|c| format!("/library/collections/{}/children", c.rating_key))).collect();
        // One that can't be read keeps what was saved last time, so a dropped request never empties a tab.
        let mut inside = self.together(&paths, |p| self.wanted(turn).and_then(|()| again(|| self.client.items(s, p))).ok()).into_iter();
        self.wanted(turn)?;
        let old = self.library.read().unwrap();
        let mut p: Vec<Playlist> = playlists.into_iter().zip(&mut inside).filter_map(|(p, items)| {
            let Some(items) = items else { return old.playlists.iter().find(|o| o.id == p.rating_key).cloned() };
            let touched = old.playlists.iter().find(|o| o.id == p.rating_key).and_then(|o| o.touched);
            Some(playlists::fill(p, items, &known, touched))
        }).filter(|p| !p.tracks.is_empty()).collect();
        p.sort_by_key(|p| (std::cmp::Reverse(p.played), p.title.to_lowercase()));
        let mut c: Vec<Collection> = collections.into_iter().zip(inside).filter_map(|(c, items)| {
            let Some(items) = items else { return old.collections.iter().find(|o| o.id == c.rating_key).cloned() };
            Some(Collection { id: c.rating_key, title: c.title, added: c.added_at, albums: items.into_iter().map(|a| a.rating_key).filter(|a| known.contains(a.as_str())).collect() })
        }).filter(|c| !c.albums.is_empty()).collect();
        c.sort_by_key(|c| c.title.to_lowercase());
        Ok((p, c))
    }

    fn together<T: Sync, R: Send>(&self, all: &[T], f: impl Fn(&T) -> R + Sync) -> Vec<R> {
        let next = AtomicUsize::new(0);
        let mut done: Vec<(usize, R)> = thread::scope(|sc| {
            let l: Vec<_> = (0..6).map(|_| sc.spawn(|| {
                let mut mine = Vec::new();
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    let Some(x) = all.get(i) else { return mine };
                    mine.push((i, f(x)));
                }
            })).collect();
            l.into_iter().flat_map(|h| h.join().unwrap()).collect()
        });
        done.sort_by_key(|d| d.0);
        done.into_iter().map(|d| d.1).collect()
    }

    fn cover(&self, thumb: &str, size: u32) -> Result<PathBuf> {
        self.picture(thumb, (size, size), size.to_string(), true)
    }

    fn photo(&self, path: &str, width: u32, height: u32) -> Result<PathBuf> { self.picture(path, (width, height), format!("{width}x{height}"), false) }

    fn picture(&self, path: &str, size: (u32, u32), name: String, upscale: bool) -> Result<PathBuf> {
        let p = picture_file(&self.dir, path, &name);
        if p.exists() { return Ok(p) }
        let (all, done) = &self.coming;
        let mut l = all.lock().unwrap();
        while l.contains(&p) { l = done.wait(l).unwrap() }
        if p.exists() { return Ok(p) }
        l.insert(p.clone());
        drop(l);
        let got = self.server().and_then(|s| self.line.seen(|| self.client.picture(&s, path, size, upscale))).and_then(|b| write(&p, &b));
        all.lock().unwrap().remove(&p);
        done.notify_all();
        got.map(|()| p)
    }

    fn facts(&self, id: &str) -> Option<Facts> {
        read::<Facts>(&self.dir.join("artists").join(format!("{id}.json"))).filter(|f| f.version == artist::VERSION)
    }

    fn learn(&self, p: &Person) -> Result<Facts> {
        if !p.id.bytes().all(|b| b.is_ascii_digit()) { return Err("bad artist".into()) }
        let dir = self.dir.join("artists");
        let plex = self.client.about(&self.server()?, &p.id)?;
        // Signed out in the meantime: the folder is gone, and stays gone.
        self.server()?;
        fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let db = artist::brainz(&plex).map_or(Ok(Value::Null), |b| self.client.audio_db(b));
        let mut whole = db.is_ok();
        let db = db.unwrap_or_default();
        let mut f = Facts::new(&plex, &db);
        let mut get = |key: &str, name: String, make: fn(&[u8]) -> Result<Vec<u8>>| -> Option<String> {
            let url = db[key].as_str().filter(|u| !u.is_empty())?;
            match self.client.audio_db_picture(url) {
                Ok(b) => make(&b).and_then(|b| write(&dir.join(&name), &b)).ok().map(|()| name),
                Err(e) => { whole &= e == "status 404" || e == "bad picture"; None }
            }
        };
        f.logo = get("strArtistLogo", format!("{}.png", p.id), artist::logo);
        if p.art.is_none() { f.back = get("strArtistFanart", format!("{}.jpg", p.id), |b| Ok(b.to_vec())) }
        if whole { f.at = now() } else if let Some(old) = self.facts(&p.id) {
            // Not being able to reach it now doesn't lose what it said before.
            f = Facts { logo: old.logo, back: old.back, from: old.from, kind: old.kind, ..f };
        }
        save(&dir.join(format!("{}.json", p.id)), &f)?;
        Ok(f)
    }

    /// Learns about the artists you've played lately. The rest wait until their page is opened.
    fn prepare_artists(&self) {
        let Ok(_one) = self.learning.try_lock() else { return };
        let all: Vec<Person> = {
            let (l, heard) = (self.library.read().unwrap(), self.heard.read().unwrap());
            let mut played: Vec<_> = l.albums.iter().filter_map(|a| Some((home::last_played(a, &heard)?, a.artist.as_str()))).collect();
            played.sort_by(|a, b| b.cmp(a));
            let mut seen = HashSet::new();
            let who: HashMap<&str, &Person> = l.artists.iter().map(|p| (p.name.as_str(), p)).collect();
            played.into_iter().filter(|p| seen.insert(p.1)).filter_map(|p| who.get(p.1).map(|p| (*p).clone())).take(artist::LATELY).collect()
        };
        let mut missed = 0;
        for p in all.iter().filter(|p| self.facts(&p.id).is_none_or(|f| f.at + artist::KEEPS < now())) {
            match self.learn(p) {
                Ok(f) if f.at > 0 => missed = 0,
                _ => missed += 1,
            }
            // Not now, then. It carries on the next time the library is read.
            if missed > 4 { return }
            // TheAudioDB allows 30 a minute.
            thread::sleep(std::time::Duration::from_millis(2300));
        }
    }

    fn artist(&self, name: &str, ask: bool) -> Result<Value> {
        let person = self.library.read().unwrap().artists.iter().find(|p| p.name == name).cloned();
        let f = person.as_ref().and_then(|p| if ask { self.learn(p).ok() } else { None }.or_else(|| self.facts(&p.id)));
        let l = self.library.read().unwrap();
        let top = album::popular(&l, name);
        let known = f.is_some();
        let f = f.unwrap_or_default();
        let owned: HashSet<&str> = l.albums.iter().map(|a| a.artist.as_str()).collect();
        let similar: Vec<Value> = f.similar.iter().filter(|s| *s != name && owned.contains(s.as_str())).take(8)
            .map(|s| json!({ "name": s, "photo": l.artists.iter().find(|p| p.name == *s).and_then(|p| p.photo.as_ref()) })).collect();
        let file = |n: Option<String>| n.map(|n| self.dir.join("artists").join(n)).filter(|p| p.exists());
        Ok(json!({ "name": name, "bio": f.bio, "kind": f.kind, "from": f.from, "similar": similar, "top": top, "logo": file(f.logo), "back": file(f.back),
            "photo": person.as_ref().and_then(|p| p.photo.as_ref()), "art": person.as_ref().and_then(|p| p.art.as_ref()), "known": known }))
    }

    fn colour(&self, thumb: &str) -> Result<()> {
        if self.palettes.read().unwrap().all.contains_key(thumb) { return Ok(()) }
        let i = image::load_from_memory(&fs::read(self.cover(thumb, SMALL)?).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?.into_rgb8();
        if i.width() < 64 || i.height() < 64 { return Err("cover too small".into()) }
        let p = colour::palette(i.as_raw(), i.width() as usize, i.height() as usize);
        self.palettes.write().unwrap().all.insert(thumb.into(), p);
        self.unsaved.fetch_add(1, Ordering::Relaxed);
        Ok(())
    }

    fn save_colours(&self, least: usize) -> Result<()> {
        if self.unsaved.load(Ordering::Relaxed) < least { return Ok(()) }
        self.unsaved.store(0, Ordering::Relaxed);
        save(&self.dir.join("palettes.json"), &*self.palettes.read().unwrap())
    }

    /// The colours of albums on screen.
    fn colours(&self, albums: &HashSet<String>) -> Result<HashMap<String, String>> {
        let thumbs: Vec<(String, String)> = self.library.read().unwrap().albums.iter().filter(|a| albums.contains(&a.id)).filter_map(|a| Some((a.id.clone(), a.thumb.clone()?))).collect();
        self.together(&thumbs, |t| self.colour(&t.1));
        let _ = self.save_colours(40);
        let known = self.palettes.read().unwrap();
        Ok(thumbs.into_iter().filter_map(|(id, t)| Some((id, known.all.get(&t)?.line()))).collect())
    }

    /// Covers and their colours, Home's first and then `count` of the rest. The reply is how many are new, and whether there are more to get.
    fn prepare(&self, count: usize) -> Result<Value> {
        let Ok(_one) = self.preparing.try_lock() else { return Ok(json!({ "new": 0, "more": false })) };
        let left = || -> (Vec<String>, Vec<String>) {
            let l = self.library.read().unwrap();
            let h = home::home(&l, &self.heard.read().unwrap(), &self.aired.read().unwrap(), None);
            let home: HashSet<String> = h.again.into_iter().map(|a| a.album).chain(h.new.into_iter().flat_map(|n| n.albums)).collect();
            let (known, no) = (self.palettes.read().unwrap(), self.hopeless.lock().unwrap());
            let (a, b): (Vec<_>, Vec<_>) = l.albums.iter().filter(|a| a.thumb.as_ref().is_some_and(|t| !known.all.contains_key(t) && !no.contains(t))).partition(|a| home.contains(&a.id));
            let thumbs = |v: Vec<&Album>| v.into_iter().filter_map(|a| a.thumb.clone()).collect();
            (thumbs(a), thumbs(b))
        };
        let (mut todo, rest) = left();
        let more = rest.len() > count;
        todo.extend(rest.into_iter().take(count));
        if todo.is_empty() {
            // Some may have been worked out before the library was opened.
            self.save_colours(1)?;
            return Ok(json!({ "new": 0, "more": more }));
        }
        let ok = self.together(&todo, |t| { self.line.unseen(); self.colour(t).is_ok() });
        let new = ok.iter().filter(|ok| **ok).count();
        // None at all is the connection, not the covers.
        if new == 0 { return Ok(json!({ "new": 0, "more": false })) }
        self.hopeless.lock().unwrap().extend(todo.into_iter().zip(ok).filter(|x| !x.1).map(|x| x.0));
        self.save_colours(1)?;
        Ok(json!({ "new": new, "more": more }))
    }

    fn perks(&self) -> Perks { *self.perks.lock().unwrap() }
    fn check_perks(&self, account: &str) {
        let (pass, sync) = (self.client.has_pass(account), self.server().ok().and_then(|s| self.client.may_download(&s)));
        let mut p = self.perks.lock().unwrap();
        *p = Perks { pass: pass.unwrap_or(p.pass), sync: sync.unwrap_or(p.sync) };
        let _ = save(&self.dir.join("perks.json"), &*p);
    }

    /// Plex's own analysis of the music needs a Plex Pass. Without it, genres and years decide.
    fn nearest(&self, id: &str) -> Vec<String> {
        if !self.perks().pass { return vec![] }
        self.server().and_then(|s| self.client.nearest(&s, id)).unwrap_or_default()
    }

    fn first(&self, artist: &str, only: Option<&HashSet<String>>) -> Option<(String, String)> {
        let mut dice = radio::Dice::new(nanos());
        let l = self.library.read().unwrap();
        radio::early(&radio::by(&l, artist, only, &mut dice), &mut dice).map(|(a, t)| (a.id.clone(), t.id.clone()))
    }

    fn keep_radio(&self, artist: &str) -> bool {
        if !self.perks().downloads() { return false }
        let (at, was) = self.keep.lock().unwrap().radio(artist);
        let Some(first) = self.first(artist, None) else { return false };
        let more = |mut not: HashSet<String>| {
            not.insert(first.1.clone());
            self.radio(artist, None, None, &not, &[artist.into()], 49, true, None)
        };
        let mut l = more(was.clone());
        if l.len() < 49 && !was.is_empty() { l = more(HashSet::new()) }
        self.keep.lock().unwrap().tune(artist, &at, [vec![first], l].concat())
    }

    fn near(&self, songs: &[String]) -> Vec<String> {
        let near = self.together(songs, |id| self.nearest(id));
        (0..near.iter().map(Vec::len).max().unwrap_or(0)).flat_map(|i| near.iter().filter_map(move |n| n.get(i).cloned())).collect()
    }

    #[allow(clippy::too_many_arguments)]
    fn radio(&self, artist: &str, track: Option<&String>, from: Option<String>, not: &HashSet<String>, last: &[String], count: usize, ask: bool, only: Option<&HashSet<String>>) -> Vec<(String, String)> {
        let mut dice = radio::Dice::new(nanos());
        let seeds: Vec<String> = if !ask { vec![] } else {
            let l = self.library.read().unwrap();
            match track {
                Some(t) => {
                    let known = |id: &String| l.tracks.values().flatten().any(|t| t.id == *id);
                    [Some(t.clone()), from].into_iter().flatten().filter(known).collect::<HashSet<_>>().into_iter().collect()
                }
                None => {
                    let all = radio::by(&l, artist, None, &mut dice);
                    (0..3).filter_map(|_| radio::early(&all, &mut dice)).map(|(_, t)| t.id.clone()).collect::<HashSet<_>>().into_iter().collect()
                }
            }
        };
        let near = self.near(&seeds);
        radio::choose(&self.library.read().unwrap(), &radio::Ask { artist, own: radio::own(track.is_some()), near: &near, not, last, count, only }, &mut dice)
    }

    /// What fits from what's saved. `near` is what the server says is closest.
    fn answer(&self, l: &Library, q: &desk::Look, near: &[String]) -> Vec<(String, String)> {
        let mut dice = radio::Dice::new(nanos());
        match q {
            desk::Look::Similar { song, not, last, only, .. } => similar::choose(l, now(), song, near, not, &desk::artists(l, last), only.as_ref(), &mut dice),
            desk::Look::Radio { radio: r, not, last, only, .. } => {
                let ask = radio::Ask { artist: &r.artist, own: radio::own(r.track.is_some()), near, not, last: &desk::artists(l, last), count: 25, only: only.as_ref() };
                radio::choose(l, &ask, &mut dice)
            }
        }
    }

    fn look(&self) -> Value {
        for again in [false, true] {
            let Some((turn, q)) = self.desk.lock().unwrap().wanted() else { return Value::Null };
            let songs = match &q {
                desk::Look::Similar { from, only, .. } => {
                    let near = if only.is_none() { self.near(from) } else { vec![] };
                    self.answer(&self.library.read().unwrap(), &q, &near)
                }
                desk::Look::Radio { radio: r, from, not, last, only } => {
                    let last = desk::artists(&self.library.read().unwrap(), last);
                    self.radio(&r.artist, r.track.as_ref(), from.clone(), not, &last, 25, only.is_none(), only.as_ref())
                }
            };
            let l = self.library.read().unwrap();
            let mut d = self.desk.lock().unwrap();
            if !d.is(turn) { return Value::Null }
            if !songs.is_empty() || again { return d.air(&l, songs) }
            d.start_over();
        }
        Value::Null
    }

    fn handle(&self, r: Request) -> Result<Value> {
        let v = |x: serde_json::Result<Value>| x.map_err(|e| e.to_string());
        match r {
            Request::Pin { platform } => v(serde_json::to_value(self.client.pin(platform.as_deref().unwrap_or("macOS"))?)),
            Request::PinToken { id, code } => Ok(json!(self.client.pin_token(id, &code)?)),
            Request::Locate { account } => {
                let s = self.client.locate(&account, &self.server()?)?;
                // Another library may be open by now, and this one has stopped.
                if let Some(old) = &mut *self.server.write().unwrap() { *old = s.clone() }
                v(serde_json::to_value(s))
            }
            Request::Rooms { at } => v(serde_json::to_value(self.speakers.find(at.as_deref()))),
            Request::RoomPlay { room, song, at, moving } => { self.speakers.play(&self.client, &self.server()?, &room, &song, at, moving)?; Ok(Value::Null) }
            Request::RoomFill { room, songs } => Ok(json!(self.speakers.fill(&self.client, &self.server()?, &room, &songs)?)),
            Request::RoomFind => v(serde_json::to_value(self.speakers.found())),
            Request::RoomResume { room } => { self.speakers.resume(&room)?; Ok(Value::Null) }
            Request::RoomPause { room } => { self.speakers.pause(&room)?; Ok(Value::Null) }
            Request::RoomSeek { room, to } => { self.speakers.seek(&room, to)?; Ok(Value::Null) }
            Request::RoomLeave { room } => { self.speakers.leave(&room)?; Ok(Value::Null) }
            Request::RoomJoin { room, with } => { self.speakers.join(&room, &with)?; Ok(Value::Null) }
            Request::RoomPart { room, with } => { self.speakers.part(&room, &with)?; Ok(Value::Null) }
            Request::RoomHand { room, to } => { self.speakers.hand(&room, &to)?; Ok(Value::Null) }
            Request::RoomState { room } => v(serde_json::to_value(self.speakers.state(&room)?)),
            Request::RoomVolume { room } => Ok(json!(self.speakers.volume(&room)?)),
            Request::SetRoomVolume { room, to } => { self.speakers.set_volume(&room, to)?; Ok(Value::Null) }
            Request::Tracks { albums } => {
                let l = self.library.read().unwrap();
                v(serde_json::to_value(albums.iter().filter_map(|a| l.tracks.get(a)).flatten().collect::<Vec<_>>()))
            }
            Request::PlaylistTracks { id } => v(serde_json::to_value(self.library.read().unwrap().playlists.iter().find(|p| p.id == id).map_or(&[][..], |p| &p.tracks))),
            Request::Home { playing } => v(serde_json::to_value(home::home(&self.library.read().unwrap(), &self.heard.read().unwrap(), &self.aired.read().unwrap(), playing.as_deref()))),
            Request::Heard { album, track, from, radio } => {
                let at = now();
                if radio { self.air(&album, at)?; return Ok(Value::Null) }
                let mut h = self.heard.write().unwrap();
                h.insert(album, Heard { at, track, from });
                save(&self.dir.join("heard.json"), &*h)?;
                Ok(Value::Null)
            }
            Request::Played { album, track, ms, radio, play } => {
                let at = now();
                if radio { self.air(&album, at)? }
                let s = self.server()?;
                let p = Play { server: s.id.clone(), track, ms, at };
                {
                    // Kept until the server has it, one way or the other, so it can't be sent twice.
                    let _one = self.reporting.lock().unwrap();
                    {
                        let mut l = self.plays.lock().unwrap();
                        l.push(p.clone());
                        let extra = l.len().saturating_sub(2000);
                        l.drain(..extra);
                        save(&self.dir.join("plays.json"), &*l)?;
                    }
                    if play.is_some_and(|n| self.live.count(s, n, p.track.clone(), ms)) { self.sent(&p) }
                }
                self.report();
                Ok(Value::Null)
            }
            Request::Playing { song, quitting } => {
                let over = self.live.set(self.server().ok(), song);
                if quitting { self.live.finish(Duration::from_secs(1)) }
                Ok(json!(over))
            }
            Request::Search { text, limit } => {
                self.warm();
                v(serde_json::to_value(self.index.read().unwrap().as_ref().map(|i| i.find(&text, limit)).unwrap_or_default()))
            }
            Request::RadioStart { artist, only } => {
                Ok(json!(self.first(&artist, only.as_ref())))
            }
            Request::Queue { act } => {
                let l = self.library.read().unwrap();
                Ok(self.desk.lock().unwrap().act(&l, act, &|q| self.answer(&l, &q, &[])))
            }
            Request::QueueLook => Ok(self.look()),
            Request::List { ask } => {
                let heard = self.heard.read().unwrap();
                Ok(lists::list(&self.library.read().unwrap(), &|a| home::last_played(a, &heard), &ask))
            }
            Request::Keep { act: keep::Act::Add { .. }, .. } if !self.perks().downloads() => Err("no-pass".into()),
            Request::Keep { act, here } => {
                let l = self.library.read().unwrap();
                v(serde_json::to_value(self.keep.lock().unwrap().act(&l, act, &here)))
            }
            Request::KeepRadio { artist } => Ok(json!(self.keep_radio(&artist))),
            Request::Perks { account } => {
                if let Some(a) = account { self.check_perks(&a) }
                let p = self.perks();
                Ok(json!({ "pass": p.pass, "downloads": p.downloads() }))
            }
            Request::Like { track, on } => self.like(track, on),
            Request::SendLikes => { self.send_likes(); Ok(Value::Null) }
            Request::Playlist { act } => self.edit(act),
            Request::InPlaylists { tracks } => Ok(json!(playlists::having(&self.library.read().unwrap(), &tracks))),
            Request::Picks { page } => v(serde_json::to_value(playlists::picks(&self.library.read().unwrap(), page))),
            Request::FindSongs { text } => {
                // In the order everything else locks them.
                let l = self.library.read().unwrap();
                self.indexed(&l);
                let i = self.index.read().unwrap();
                v(serde_json::to_value(playlists::matching(&l, i.as_ref().map(|i| i.find(&text, 100)).unwrap_or_default())))
            }
            Request::Sync => { self.sync()?; Ok(Value::Null) }
            Request::Artist { name, ask } => self.artist(&name, ask),
            Request::PrepareArtists => { self.prepare_artists(); Ok(Value::Null) }
            Request::Picture { path, width, height } => {
                if !path.starts_with('/') { return Err("bad picture".into()) }
                Ok(json!(self.photo(&path, width, height)?))
            }
            Request::Cover { album, size } => {
                let thumb = self.library.read().unwrap().albums.iter().find(|a| a.id == album).and_then(|a| a.thumb.clone()).ok_or("no cover")?;
                Ok(json!(self.cover(&thumb, size)?))
            }
            Request::Palettes => {
                let known = self.palettes.read().unwrap();
                let l = self.library.read().unwrap();
                let m: HashMap<&str, String> = l.albums.iter().filter_map(|a| Some((a.id.as_str(), known.all.get(a.thumb.as_ref()?)?.line()))).collect();
                v(serde_json::to_value(m))
            }
            Request::PrepareCovers { count } => self.prepare(count),
            Request::Colours { albums } => v(serde_json::to_value(self.colours(&albums)?)),
            Request::Stream { part } => {
                let s = self.server()?;
                if !part.starts_with('/') { return Err("bad part".into()) }
                Ok(json!({ "url": format!("{}{part}", s.url), "token": s.token }))
            }
            Request::Feed { track, at, ms } => {
                self.server()?;
                self.feeds.start(&self.client, &self.server, track, at, ms).map(|(id, path)| json!({ "id": id, "path": path }))
            }
            Request::Fed { id } => self.feeds.look(id).map_or(Err("gone".into()), |f| v(serde_json::to_value(f))),
            Request::Ahead { seconds, whole } => Ok(json!(self.line.say(seconds, whole))),
            Request::FeedAgain => { self.feeds.again(); Ok(Value::Null) }
            Request::FeedStop { id } => { self.feeds.stop(id); Ok(Value::Null) }
            _ => Err("not here".into()),
        }
    }
}

/// # Safety
/// Both arguments are valid C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tt_open(dir: *const c_char, client_id: *const c_char) -> *const App {
    let s = |p| unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
    Arc::into_raw(Arc::new(App::open(Path::new(&s(dir)), &s(client_id))))
}

/// # Safety
/// `engine` came from `tt_open`, and `request` is a valid C string. Give the reply to `tt_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tt_call(engine: *const App, request: *const c_char) -> *mut c_char {
    let (e, r) = unsafe { (&*engine, CStr::from_ptr(request).to_string_lossy()) };
    let reply = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| e.call(&r))).unwrap_or_else(|_| r#"{"error":"crash"}"#.into());
    CString::new(reply).unwrap_or_default().into_raw()
}

/// # Safety
/// `reply` came from `tt_call` and hasn't been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tt_free(reply: *mut c_char) {
    drop(unsafe { CString::from_raw(reply) })
}

fn again<T>(f: impl Fn() -> Result<T>) -> Result<T> {
    for wait in [150, 600] {
        if let Ok(v) = f() { return Ok(v) }
        thread::sleep(std::time::Duration::from_millis(wait));
    }
    f()
}
