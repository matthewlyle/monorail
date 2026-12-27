//! Playlists you make. Each change goes to the server first, so the app never shows one that wasn't saved.
use crate::{Album, Engine, Library, Playlist, Result, Track, file, likes, now, plex::{Item, Server}, save, search::{Hit, Kind}, shown, sonos::once};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{cmp::Reverse, collections::{HashMap, HashSet}, sync::atomic::Ordering};

/// The most songs in one request, so its address never gets too long for the server.
const BATCH: usize = 200;
const PICKS: usize = 12;
const MATCHES: usize = 48;

#[derive(Deserialize)]
#[serde(tag = "act", rename_all = "snake_case")]
pub(crate) enum Act {
    Make { title: String, tracks: Vec<String> },
    /// Songs that are already in it are left out.
    Add { id: String, tracks: Vec<String> },
    /// The song is named too, in case the playlist has changed somewhere else.
    Remove { id: String, index: usize, track: String },
    Move { id: String, from: usize, to: usize, track: String },
    /// Puts back a song that was removed.
    PutBack { id: String, index: usize, track: String },
    /// Takes back songs that were just added.
    TakeBack { id: String, tracks: Vec<String> },
    Rename { id: String, title: String },
    Delete { id: String },
}

pub(crate) fn yes(v: &Value) -> bool { v == true || v == 1 || v == "1" }

pub(crate) fn fill(p: Item, items: Vec<Item>, known: &HashSet<&str>, touched: Option<u64>) -> Playlist {
    Playlist {
        id: p.rating_key, title: p.title, played: p.last_viewed_at, added: p.added_at, smart: yes(&p.smart), touched,
        tracks: items.into_iter().filter(|t| known.contains(t.parent_rating_key.as_str())).filter_map(|t| file(t.media).map(|(part, kbps, bytes)| Track {
            part, kbps, bytes, id: t.rating_key, album: t.parent_rating_key, title: t.title, artist: Some(t.original_title.unwrap_or(t.grandparent_title)),
            disc: t.parent_index, number: t.index, ms: t.duration.unwrap_or(0), played: t.last_viewed_at, plays: t.view_count, fans: t.rating_count.as_u64().unwrap_or(0),
        })).collect(),
    }
}

fn why(e: String) -> String {
    match e.as_str() { "signed-out" | "status 403" => "not-allowed".into(), "status 404" => "gone".into(), _ => e }
}

fn title(t: &str) -> Result<String> {
    let t = t.split_whitespace().collect::<Vec<_>>().join(" ");
    if t.is_empty() { Err("no-name".into()) } else { Ok(t) }
}

/// Which playlists of your own have all of these songs.
pub(crate) fn having(l: &Library, tracks: &[String]) -> Vec<String> {
    l.playlists.iter().filter(|p| p.yours() && !tracks.is_empty()).filter(|p| {
        let has: HashSet<&str> = p.tracks.iter().map(|t| t.id.as_str()).collect();
        tracks.iter().all(|t| has.contains(t.as_str()))
    }).map(|p| p.id.clone()).collect()
}

/// Songs to start a playlist with, one from each artist: the ones you like and play, then the ones most people know.
pub(crate) fn picks(l: &Library, page: usize) -> Vec<Track> {
    let mut best: HashMap<&str, ((bool, u64, u64), &Album, &Track)> = HashMap::new();
    for a in &l.albums {
        for t in l.tracks.get(&a.id).into_iter().flatten() {
            let at = t.played.unwrap_or(0).max(l.liked.get(&t.id).copied().unwrap_or(0));
            let rank = (at > 0, at, t.fans);
            let e = best.entry(&a.artist).or_insert((rank, a, t));
            if rank > e.0 { *e = (rank, a, t) }
        }
    }
    let mut all: Vec<_> = best.into_values().collect();
    all.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.2.id.cmp(&b.2.id)));
    let pages = (all.len() / PICKS).max(1);
    all.into_iter().skip(page % pages * PICKS).take(PICKS).map(|(_, a, t)| {
        let mut t = t.clone();
        t.artist.get_or_insert_with(|| a.artist.clone());
        t
    }).collect()
}

/// Songs for what someone typed: by their name, their artist or their album.
pub(crate) fn matching(l: &Library, hits: Vec<&Hit>) -> Vec<Track> {
    let mut out: Vec<Track> = vec![];
    let mut had = HashSet::new();
    for (i, h) in hits.into_iter().enumerate() {
        // Only the best match is worth all of someone's songs.
        let most = if i == 0 { MATCHES } else { 6 };
        let of = |a: &Album| l.tracks.get(&a.id).into_iter().flatten().map(|t| (a.artist.clone(), t)).collect::<Vec<_>>();
        let songs = match h.kind {
            Kind::Song => l.albums.iter().find(|a| a.id == h.album).map(|a| of(a).into_iter().filter(|x| x.1.id == h.id).collect()).unwrap_or_default(),
            Kind::Record => l.albums.iter().find(|a| a.id == h.id).map(of).unwrap_or_default(),
            Kind::Artist => {
                let mut s: Vec<_> = l.albums.iter().filter(|a| a.artist == h.id).flat_map(of).collect();
                s.sort_by_key(|x| Reverse(x.1.fans));
                let mut names = HashSet::new();
                s.retain(|x| names.insert(x.1.title.to_lowercase()));
                s
            }
            _ => vec![],
        };
        for (artist, t) in songs.into_iter().take(most) {
            if out.len() == MATCHES { return out }
            if had.insert(t.id.clone()) {
                let mut t = t.clone();
                t.artist.get_or_insert(artist);
                out.push(t);
            }
        }
    }
    out
}

impl Engine {
    /// The reply is the playlist as it is now, or nothing when it's gone or has no songs left.
    pub(crate) fn edit(&self, act: Act) -> Result<Value> {
        let _one = self.editing.lock().unwrap();
        let s = self.server()?;
        let r = self.change(&s, act).map_err(why);
        // Even one that failed halfway may have changed something.
        self.edits.fetch_add(1, Ordering::SeqCst);
        r
    }

    fn change(&self, s: &Server, act: Act) -> Result<Value> {
        let c = &self.client;
        let mut added = vec![];
        let id = match act {
            Act::Make { title: t, tracks } => {
                let (t, tracks) = (title(&t)?, self.real(tracks)?);
                let mut parts = tracks.chunks(BATCH);
                let id = c.make_playlist(s, &t, parts.next().unwrap_or(&[]))?;
                for p in parts { c.add_to_playlist(s, &id, p)? }
                added = tracks;
                id
            }
            Act::Add { id, tracks } => {
                self.own(&id)?;
                let has: HashSet<String> = c.playlist_items(s, &id)?.into_iter().map(|t| t.rating_key).collect();
                let new: Vec<String> = self.real(tracks)?.into_iter().filter(|t| !has.contains(t)).collect();
                for p in new.chunks(BATCH) { c.add_to_playlist(s, &id, p)? }
                added = new;
                id
            }
            Act::Remove { id, index, track } => {
                self.own(&id)?;
                let all = self.places(s, &id, index, &track)?;
                c.remove_from_playlist(s, &id, &all[index].0)?;
                id
            }
            Act::Move { id, from, to, track } => {
                self.own(&id)?;
                let mut all = self.places(s, &id, from, &track)?;
                let x = all.remove(from);
                let to = to.min(all.len());
                c.move_in_playlist(s, &id, &x.0, to.checked_sub(1).map(|i| all[i].0.as_str()))?;
                id
            }
            Act::PutBack { id, index, track } => {
                self.own(&id)?;
                let before: HashSet<String> = c.playlist_items(s, &id)?.iter().map(Item::place).collect();
                c.add_to_playlist(s, &id, &self.real(vec![track.clone()])?)?;
                let all = self.seen(c.playlist_items(s, &id)?);
                let new = all.iter().find(|x| !before.contains(&x.0)).ok_or("changed")?;
                let rest: Vec<_> = all.iter().filter(|x| x.0 != new.0).collect();
                let to = index.min(rest.len());
                if to < rest.len() { c.move_in_playlist(s, &id, &new.0, to.checked_sub(1).map(|i| rest[i].0.as_str()))? }
                id
            }
            Act::TakeBack { id, tracks } => {
                self.own(&id)?;
                let gone: HashSet<String> = tracks.into_iter().collect();
                for i in c.playlist_items(s, &id)?.iter().filter(|t| gone.contains(&t.rating_key)) { c.remove_from_playlist(s, &id, &i.place())? }
                id
            }
            Act::Rename { id, title: t } => {
                self.own(&id)?;
                c.rename_playlist(s, &id, &title(&t)?)?;
                id
            }
            Act::Delete { id } => {
                self.own(&id)?;
                match c.delete_playlist(s, &id) { Err(e) if e == "status 404" => {} r => r? }
                self.place(&id, None)?;
                return Ok(json!({ "playlist": null, "added": [] }));
            }
        };
        let p = self.fetch(s, &id)?;
        let v = json!({ "playlist": (!p.tracks.is_empty()).then(|| shown(&p)), "added": added });
        self.place(&id, Some(p))?;
        Ok(v)
    }

    /// Smart playlists choose their own songs, and Liked Songs is made here. One that was just emptied isn't in the library, and is still yours.
    fn own(&self, id: &str) -> Result<()> {
        let l = self.library.read().unwrap();
        if id == likes::ID || id.is_empty() || !id.bytes().all(|b| b.is_ascii_digit()) || l.playlists.iter().any(|p| p.id == id && !p.yours()) { Err("not-allowed".into()) } else { Ok(()) }
    }

    fn real(&self, tracks: Vec<String>) -> Result<Vec<String>> {
        let l = self.library.read().unwrap();
        let known: HashSet<&str> = l.tracks.values().flatten().map(|t| t.id.as_str()).collect();
        let all: Vec<String> = once(tracks).into_iter().filter(|t| known.contains(t.as_str())).collect();
        if all.is_empty() { Err("no-songs".into()) } else { Ok(all) }
    }

    /// The songs the app shows, by their place in the server's list. It leaves out ones from other libraries, so the numbers differ.
    fn seen(&self, items: Vec<Item>) -> Vec<(String, String)> {
        let l = self.library.read().unwrap();
        items.into_iter().filter(|t| l.tracks.contains_key(&t.parent_rating_key) && t.media.iter().any(|m| m.parts.iter().any(|p| !p.key.is_empty()))).map(|t| (t.place(), t.rating_key)).collect()
    }

    fn places(&self, s: &Server, id: &str, index: usize, track: &str) -> Result<Vec<(String, String)>> {
        let all = self.seen(self.client.playlist_items(s, id)?);
        if all.get(index).is_some_and(|x| x.1 == track) { return Ok(all) }
        // It was changed on another device, so what's shown here is old.
        let p = self.fetch(s, id)?;
        self.place(id, Some(p))?;
        Err("changed".into())
    }

    fn fetch(&self, s: &Server, id: &str) -> Result<Playlist> {
        let p = self.client.items(s, &format!("/playlists/{id}"))?.into_iter().next().ok_or("status 404")?;
        let items = self.client.playlist_items(s, id)?;
        let l = self.library.read().unwrap();
        Ok(fill(p, items, &l.albums.iter().map(|a| a.id.as_str()).collect(), Some(now())))
    }

    fn place(&self, id: &str, p: Option<Playlist>) -> Result<()> {
        // Signed out, or moved to another library, in the meantime.
        self.server()?;
        let mut l = self.library.write().unwrap();
        let p = p.filter(|p| !p.tracks.is_empty());
        if let Some(i) = &mut *self.index.write().unwrap() { i.playlist(id, p.as_ref()) }
        let at = l.playlists.iter().position(|x| x.id == id);
        match (at, p) {
            (Some(i), Some(p)) => l.playlists[i] = p,
            (Some(i), None) => { l.playlists.remove(i); }
            (None, Some(p)) => l.playlists.push(p),
            (None, None) => {}
        }
        l.playlists.sort_by_key(|p| (p.id != likes::ID, Reverse(p.played), p.title.to_lowercase()));
        save(&self.dir.join("library.json"), &*l)
    }
}

#[cfg(test)]
mod tests {
    use crate::App;
    use serde_json::{Value, json};
    use std::{fs, io::{BufRead, BufReader, Read, Write}, net::TcpListener, sync::{Arc, Mutex}, thread};

    /// A playlist on a stand-in server: its title and its songs, each with the number of its place.
    #[derive(Default)]
    struct Fake { title: String, songs: Vec<(u32, String)>, next: u32, refuse: bool }

    fn serve(f: Arc<Mutex<Fake>>) -> String {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", l.local_addr().unwrap());
        thread::spawn(move || for s in l.incoming() {
            let (mut s, f) = (s.unwrap(), f.clone());
            thread::spawn(move || {
                let mut r = BufReader::new(s.try_clone().unwrap());
                loop {
                    let (mut first, mut length) = (String::new(), 0);
                    if r.read_line(&mut first).unwrap_or(0) == 0 { return }
                    loop {
                        let mut h = String::new();
                        r.read_line(&mut h).unwrap();
                        if h.trim().is_empty() { break }
                        if let Some(n) = h.to_lowercase().strip_prefix("content-length:") { length = n.trim().parse().unwrap() }
                    }
                    r.read_exact(&mut vec![0; length]).unwrap();
                    let (code, body) = answer(&mut f.lock().unwrap(), &first);
                    write!(s, "HTTP/1.1 {code} OK\r\nContent-Length: {}\r\nContent-Type: application/json\r\n\r\n{body}", body.len()).unwrap();
                }
            });
        });
        url
    }

    fn answer(f: &mut Fake, line: &str) -> (u16, String) {
        let mut w = line.split(' ');
        let (method, url) = (w.next().unwrap(), w.next().unwrap());
        let (path, q) = url.split_once('?').unwrap_or((url, ""));
        let q = |k: &str| q.split('&').find_map(|p| p.strip_prefix(&format!("{k}="))).map(|v| v.replace("%2F", "/").replace("%2C", ",").replace("%3A", ":").replace("%20", " "));
        let part: Vec<&str> = path.split('/').skip(2).collect();
        if f.refuse && method != "GET" { return (403, String::new()) }
        let add = |f: &mut Fake| {
            let uri = q("uri").unwrap();
            let l = uri.strip_prefix("server://home/com.plexapp.plugins.library/library/metadata/").unwrap();
            for id in l.split(',') { f.next += 1; f.songs.push((f.next, id.into())) }
        };
        match (method, part.as_slice()) {
            ("POST", []) => { assert_eq!((q("type").as_deref(), q("smart").as_deref()), (Some("audio"), Some("0"))); f.title = q("title").unwrap(); add(f) }
            ("PUT", ["9", "items"]) => add(f),
            ("PUT", ["9", "items", x, "move"]) => {
                let i = f.songs.iter().position(|s| s.0.to_string() == *x).unwrap();
                let s = f.songs.remove(i);
                let to = q("after").map_or(0, |a| f.songs.iter().position(|s| s.0.to_string() == a).unwrap() + 1);
                f.songs.insert(to, s);
            }
            ("DELETE", ["9", "items", x]) => f.songs.retain(|s| s.0.to_string() != *x),
            ("DELETE", ["9"]) => { f.title.clear(); f.songs.clear() }
            ("PUT", ["9"]) => f.title = q("title").unwrap(),
            ("GET", ["9", "items"]) => {
                let l: Vec<Value> = f.songs.iter().map(|(n, id)| json!({ "ratingKey": id, "playlistItemID": n, "parentRatingKey": if id == "999" { "elsewhere" } else { "7" }, "title": id, "grandparentTitle": "Someone", "Media": [{ "Part": [{ "key": "/p" }] }] })).collect();
                return (200, json!({ "MediaContainer": { "Metadata": l } }).to_string());
            }
            _ => {}
        }
        (200, json!({ "MediaContainer": { "Metadata": [{ "ratingKey": "9", "title": f.title, "smart": false }] } }).to_string())
    }

    fn open(name: &str) -> (App, Arc<Mutex<Fake>>, std::path::PathBuf) {
        let f = Arc::new(Mutex::new(Fake::default()));
        let dir = std::env::temp_dir().join(format!("tinytunes-playlists-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let t = |i: u32| json!({ "id": i.to_string(), "album": "7", "title": format!("Song {i}"), "artist": null, "disc": 1, "number": i, "ms": 1000, "part": "/p", "fans": i });
        let smart = json!({ "id": "5", "title": "Recently Played", "played": 9, "smart": true, "tracks": [t(1)] });
        let l = json!({ "server": "home", "albums": [{ "id": "7", "title": "Album", "artist": "Someone", "year": 2000, "added": 1, "played": null, "thumb": null }], "tracks": { "7": (1..=450).map(t).collect::<Vec<_>>() }, "playlists": [smart] });
        fs::write(dir.join("library.json"), l.to_string()).unwrap();
        let a = App::open(&dir, "test");
        ask(&a, json!({ "op": "use_server", "server": { "id": "home", "name": "", "url": serve(f.clone()), "token": "t", "section": "5" } }));
        (a, f, dir)
    }
    fn raw(a: &App, q: Value) -> Value { serde_json::from_str(&a.call(&q.to_string())).unwrap() }
    fn ask(a: &App, q: Value) -> Value { let mut r = raw(a, q); assert!(r["error"].is_null(), "{r}"); r["ok"].take() }
    fn edit(a: &App, mut q: Value) -> Value { q["op"] = json!("playlist"); q["id"] = q.get("id").cloned().unwrap_or(json!("9")); ask(a, q) }
    fn fails(a: &App, mut q: Value) -> String { q["op"] = json!("playlist"); raw(a, q)["error"].as_str().unwrap_or("nothing").into() }
    fn songs(a: &App) -> String { ask(a, json!({ "op": "playlist_tracks", "id": "9" })).as_array().unwrap().iter().map(|t| t["id"].as_str().unwrap()).collect::<Vec<_>>().join(" ") }

    #[test]
    fn one_you_make_can_be_changed_in_every_way() {
        let (a, f, dir) = open("all");
        let r = edit(&a, json!({ "act": "make", "title": "  Late   night ", "tracks": ["1", "2", "2", "3", "nothing"] }));
        assert_eq!((&r["playlist"]["title"], &r["playlist"]["count"], &r["playlist"]["yours"]), (&json!("Late night"), &json!(3), &json!(true)));
        assert_eq!(edit(&a, json!({ "act": "add", "tracks": ["3", "4"] }))["added"], json!(["4"]));
        assert_eq!(ask(&a, json!({ "op": "in_playlists", "tracks": ["1", "4"] })), json!(["9"]));
        assert_eq!(ask(&a, json!({ "op": "in_playlists", "tracks": ["1", "5"] })), json!([]));
        edit(&a, json!({ "act": "move", "from": 3, "to": 0, "track": "4" }));
        assert_eq!(songs(&a), "4 1 2 3");
        edit(&a, json!({ "act": "move", "from": 0, "to": 2, "track": "4" }));
        assert_eq!(songs(&a), "1 2 4 3");
        edit(&a, json!({ "act": "remove", "index": 1, "track": "2" }));
        assert_eq!(songs(&a), "1 4 3");
        edit(&a, json!({ "act": "put_back", "index": 1, "track": "2" }));
        assert_eq!(songs(&a), "1 2 4 3");
        edit(&a, json!({ "act": "take_back", "tracks": ["4"] }));
        assert_eq!(songs(&a), "1 2 3");
        edit(&a, json!({ "act": "rename", "title": "Later" }));
        let found = |a: &App, t: &str| ask(a, json!({ "op": "search", "text": t, "limit": 5 })).as_array().unwrap().iter().any(|h| h["kind"] == "playlist");
        assert_eq!((found(&a, "later"), found(&a, "late night"), f.lock().unwrap().title.as_str()), (true, false, "Later"));
        assert_eq!(songs(&App::open(&dir, "test")), "1 2 3");
        assert!(edit(&a, json!({ "act": "delete" }))["playlist"].is_null());
        assert!(!found(&a, "later") && f.lock().unwrap().songs.is_empty());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_long_queue_is_sent_in_parts_and_stays_in_order() {
        let (a, _, dir) = open("long");
        let all: Vec<String> = (1..=450).rev().map(|i| i.to_string()).collect();
        assert_eq!(edit(&a, json!({ "act": "make", "title": "Long", "tracks": all }))["playlist"]["count"], json!(450));
        assert_eq!(songs(&a), all.join(" "));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn songs_from_another_library_keep_their_place_and_one_changed_elsewhere_isnt_guessed_at() {
        let (a, f, dir) = open("mixed");
        edit(&a, json!({ "act": "make", "title": "Mixed", "tracks": ["1", "2", "3"] }));
        f.lock().unwrap().songs.insert(1, (77, "999".into()));
        edit(&a, json!({ "act": "move", "from": 2, "to": 0, "track": "3" }));
        assert_eq!(f.lock().unwrap().songs.iter().map(|s| s.1.clone()).collect::<Vec<_>>(), ["3", "1", "999", "2"]);
        edit(&a, json!({ "act": "remove", "index": 2, "track": "2" }));
        assert_eq!(songs(&a), "3 1");
        f.lock().unwrap().songs.remove(0);
        assert_eq!(fails(&a, json!({ "act": "remove", "id": "9", "index": 0, "track": "3" })), "changed");
        assert_eq!(songs(&a), "1");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_last_song_can_be_put_back() {
        let (a, _, dir) = open("empty");
        edit(&a, json!({ "act": "make", "title": "One", "tracks": ["1"] }));
        assert!(edit(&a, json!({ "act": "remove", "index": 0, "track": "1" }))["playlist"].is_null());
        assert_eq!(edit(&a, json!({ "act": "put_back", "index": 0, "track": "1" }))["playlist"]["title"], json!("One"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn what_cant_be_changed_says_why_and_nothing_is_shown_that_wasnt_saved() {
        let (a, f, dir) = open("no");
        assert_eq!(fails(&a, json!({ "act": "rename", "id": "5", "title": "Mine" })), "not-allowed");
        assert_eq!(fails(&a, json!({ "act": "delete", "id": "liked" })), "not-allowed");
        assert_eq!(fails(&a, json!({ "act": "make", "title": "  ", "tracks": ["1"] })), "no-name");
        assert_eq!(fails(&a, json!({ "act": "make", "title": "None", "tracks": [] })), "no-songs");
        f.lock().unwrap().refuse = true;
        assert_eq!(fails(&a, json!({ "act": "make", "title": "No", "tracks": ["1"] })), "not-allowed");
        assert_eq!(songs(&a), "");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn songs_to_start_with_are_your_own_first_and_one_from_each_artist() {
        let t = |id: &str, album: &str, played: Value, fans: u32| json!({ "id": id, "album": album, "title": id, "artist": null, "disc": 1, "number": 1, "ms": 1, "part": "/p", "played": played, "fans": fans });
        let a = |id: &str, artist: &str| json!({ "id": id, "title": id, "artist": artist, "year": 2000, "added": 1, "played": null, "thumb": null });
        let mut l = json!({ "server": "home", "albums": [a("1", "A"), a("2", "B"), a("3", "A")], "tracks": { "1": [t("10", "1", Value::Null, 900)], "2": [t("20", "2", Value::Null, 5), t("21", "2", json!(50), 1)], "3": [t("30", "3", Value::Null, 950)] } });
        let ids = |l: &Value, page| super::picks(&serde_json::from_value(l.clone()).unwrap(), page).into_iter().map(|t| t.id + &t.artist.unwrap()).collect::<Vec<_>>();
        assert_eq!(ids(&l, 0), ["21B", "30A"]);
        assert_eq!(ids(&l, 5), ["21B", "30A"]);
        l["liked"] = json!({ "10": 60 });
        assert_eq!(ids(&l, 0), ["10A", "21B"]);
    }

    #[test]
    fn songs_are_found_by_name_artist_and_album() {
        let t = |id: &str, album: &str, title: &str, fans: u32| json!({ "id": id, "album": album, "title": title, "artist": null, "disc": 1, "number": 1, "ms": 1, "part": "/p", "played": null, "fans": fans });
        let a = |id: &str, artist: &str, title: &str| json!({ "id": id, "title": title, "artist": artist, "year": 2000, "added": 1, "played": null, "thumb": null });
        let l: crate::Library = serde_json::from_value(json!({ "server": "home", "albums": [a("1", "High Vis", "Blending"), a("2", "High Vis", "Guided Tour"), a("3", "Someone", "Trauma Bonds")],
            "tracks": { "1": [t("10", "1", "Talk for Hours", 5), t("11", "1", "Trauma Bonds", 9)], "2": [t("20", "2", "Mob DLA", 7), t("21", "2", "Trauma Bonds", 1)], "3": [t("30", "3", "Intro", 0)] } })).unwrap();
        let i = crate::search::Index::new(&l);
        let find = |q: &str| super::matching(&l, i.find(q, 100)).into_iter().map(|t| t.id).collect::<Vec<_>>();
        assert_eq!(find("high vis")[..3], ["11", "20", "10"]);
        assert_eq!(find("mob"), ["20"]);
        let mut all = find("trauma bonds");
        all.sort();
        assert_eq!(all, ["11", "21", "30"]);
        assert!(find("zzz").is_empty());
    }
}
