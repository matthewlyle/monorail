//! Playing on Sonos speakers. They're told what to do over the home network, and fetch each song from the Plex server themselves.
//! A speaker can only take a key inside the address, so it gets a temporary one the server made. Without that, nothing is sent.
use crate::plex::{Client, Result, Server};
use serde::{Deserialize, Serialize};
use std::{collections::{HashMap, HashSet}, net::{Ipv4Addr, UdpSocket}, path::{Path, PathBuf}, sync::{Mutex, RwLock, atomic::{AtomicU64, Ordering}}, thread, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
use ureq::Agent;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Room {
    pub id: String,
    pub name: String,
    pub volume: Option<u8>,
    /// The room it plays along with.
    pub lead: Option<String>,
    #[serde(skip)]
    base: String,
    /// It plays in step with another room.
    #[serde(skip)]
    joined: bool,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct State {
    /// playing, paused, stopped, or moving while it's getting ready.
    pub state: &'static str,
    /// The song, when it's one that was sent from here.
    pub track: Option<String>,
    /// Which one in the app's list it is, since a song can be in it twice.
    pub item: Option<u64>,
    /// Where it is in its own queue, from 1. After the last song a speaker stops and goes back to 1.
    pub place: usize,
    /// Something is loaded that wasn't sent from here.
    pub other: bool,
    pub at: f64,
    /// The first room was taken out in the Sonos app, and this one carries on for it.
    pub lead: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct Found {
    pub room: Room,
    pub now: State,
}

#[derive(Deserialize)]
pub struct Song {
    pub item: u64,
    pub id: String,
    pub part: String,
    pub title: String,
    pub artist: String,
    pub album: String,
}

impl Song {
    fn fits(&self) -> bool {
        self.part.starts_with('/') && !self.part.contains(char::is_whitespace) && !self.id.is_empty() && self.id.bytes().all(|b| b.is_ascii_digit())
    }
}

/// What's in the address of each song a speaker is given, so it can be recognised later, even by an app that has been closed in between.
/// `owner` is this copy of the app, because a phone may be playing to the same speaker. `from` is the second a converted song starts at.
#[derive(Clone, Debug, PartialEq)]
struct Mark { owner: String, count: u64, item: u64, track: String, from: u64 }

impl Mark {
    fn text(&self) -> String { format!("tt{}.{}.{}.{}.{}", self.owner, self.count, self.item, self.track, self.from) }
    fn read(link: &str) -> Option<Mark> {
        let m = link.split_once("mark=tt")?.1.split(['&', '<', '"']).next()?;
        let mut p = m.split('.');
        let m = Mark { owner: p.next()?.into(), count: p.next()?.parse().ok()?, item: p.next()?.parse().ok()?, track: p.next()?.into(), from: p.next()?.parse().ok()? };
        p.next().is_none().then_some(m)
    }
}

/// What a speaker is on. `place` is where that is in its own queue, from 1.
struct Now { state: &'static str, at: f64, link: String, place: usize }

fn converts(link: &str) -> bool { link.contains("/transcode/") }

/// How many songs at the start and at the end are already right. Whatever is between them has to change.
fn same(have: &[u64], want: &[u64]) -> (usize, usize) {
    let a = have.iter().zip(want).take_while(|(x, y)| x == y).count();
    let b = have[a..].iter().rev().zip(want[a..].iter().rev()).take_while(|(x, y)| x == y).count();
    (a, b)
}

pub struct Speakers {
    agent: Agent,
    rooms: RwLock<HashMap<String, Room>>,
    owner: String,
    /// The last song each room was asked to play.
    asked: Mutex<HashMap<String, String>>,
    /// Whether Sonos can play a song's own file. It's asked once for each song.
    plays: Mutex<HashMap<String, bool>>,
    /// How a room's own queue was set to play, for putting back. It's kept in a file, because the app may be closed in between.
    modes: Mutex<HashMap<String, String>>,
    file: PathBuf,
    /// Places in a speaker's queue shift when it changes, so only one thing changes it at a time.
    editing: Mutex<()>,
    key: Mutex<Option<(Instant, String, String)>>,
    count: AtomicU64,
    /// Rooms that were joined to another from here.
    along: Mutex<HashMap<String, Vec<String>>>,
    /// Goes up when that changes, so an answer from before it isn't believed.
    changes: AtomicU64,
}

fn tag<'a>(x: &'a str, t: &str) -> Option<&'a str> {
    let a = x.find(&format!("<{t}>"))? + t.len() + 2;
    Some(&x[a..a + x[a..].find(&format!("</{t}>"))?])
}

fn attr(x: &str, name: &str) -> Option<String> {
    let a = x.find(&format!(" {name}=\""))? + name.len() + 3;
    Some(plain(&x[a..a + x[a..].find('"')?]))
}

fn plain(s: &str) -> String {
    s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&#39;", "'").replace("&amp;", "&")
}

fn safe(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

fn seconds(t: &str) -> f64 {
    t.split(':').try_fold(0.0, |n, p| p.parse::<f64>().ok().map(|p| n * 60.0 + p)).unwrap_or(0.0)
}

fn clock(s: f64) -> String {
    let s = s.max(0.0) as u64;
    format!("{}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
}

/// Speakers named by a check, instead of the real ones. Only ever on this computer.
fn stand_ins() -> Option<Vec<String>> {
    if let Ok(l) = std::env::var("TINYTUNES_SPEAKERS") {
        return Some(l.split(',').filter(|b| b.starts_with("http://127.0.0.1:")).map(Into::into).collect());
    }
    // A check without stand-ins must never reach a real speaker.
    std::env::var_os("TINYTUNES_TEST_SERVER").map(|_| vec![])
}

/// The address in a speaker's own description, kept only when it's a home one on Sonos's port.
fn base(location: &str) -> Option<String> {
    let host = location.strip_prefix("http://")?.split('/').next()?;
    let (ip, port) = host.split_once(':')?;
    let ip: Ipv4Addr = ip.parse().ok()?;
    let ok = port == "1400" && (ip.is_private() || ip.is_link_local()) || ip.is_loopback() && stand_ins().is_some();
    ok.then(|| format!("http://{host}"))
}

/// Every room in the household. One speaker knows about all of them.
fn rooms(x: &str) -> Vec<Room> {
    let x = plain(tag(x, "ZoneGroupState").unwrap_or(""));
    let mut all = Vec::new();
    for g in x.split("<ZoneGroup ").skip(1) {
        let first = attr(&format!(" {g}"), "Coordinator");
        let members: Vec<&str> = g.split("<ZoneGroupMember ").skip(1).map(|m| m.split('>').next().unwrap_or("")).map(|m| m.trim_end_matches('/')).collect();
        // Split leaves the first attribute without the space `attr` looks for.
        let shown: Vec<String> = members.iter().map(|m| format!(" {m}")).filter(|m| attr(m, "Invisible").as_deref() != Some("1")).collect();
        for m in &shown {
            if let (Some(id), Some(name), Some(base)) = (attr(m, "UUID"), attr(m, "ZoneName"), attr(m, "Location").and_then(|l| base(&l))) {
                let lead = first.clone().filter(|l| *l != id && shown.len() > 1);
                all.push(Room { id, name, volume: None, lead, base, joined: shown.len() > 1 });
            }
        }
    }
    all.sort_by_key(|r| r.name.to_lowercase());
    all
}

/// Asks the network for speakers and waits a moment for answers.
fn listen() -> Vec<String> {
    const ASK: &[u8] = b"M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:ZonePlayer:1\r\n\r\n";
    let Ok(s) = UdpSocket::bind("0.0.0.0:0") else { return vec![] };
    let _ = s.set_read_timeout(Some(Duration::from_millis(250)));
    let (start, mut found, mut b, mut asked) = (Instant::now(), Vec::<String>::new(), [0u8; 2048], 0);
    while start.elapsed() < Duration::from_millis(if found.is_empty() { 2500 } else { 700 }) {
        // Asked a few times, because these messages can get lost.
        if start.elapsed().as_millis() >= asked * 300 && asked < 4 {
            let _ = s.send_to(ASK, "239.255.255.250:1900");
            asked += 1;
        }
        let Ok((n, _)) = s.recv_from(&mut b) else { continue };
        let text = String::from_utf8_lossy(&b[..n]).into_owned();
        let place = text.lines().find_map(|l| l.split_once(':').filter(|(k, _)| k.eq_ignore_ascii_case("location")).map(|(_, v)| v.trim().to_owned()));
        if let Some(b) = place.and_then(|p| base(&p)) && !found.contains(&b) { found.push(b) }
    }
    found
}

const PLAY: &str = "AVTransport";
const LISTS: &str = "ContentDirectory";
const SOUND: &str = "RenderingControl";
const MAIN: &str = "<Channel>Master</Channel>";

impl Speakers {
    pub fn new(client: &str, dir: &Path) -> Self {
        let file = dir.join("modes.json");
        let agent = Agent::config_builder()
            .timeout_connect(Some(Duration::from_secs(2)))
            .timeout_global(Some(Duration::from_secs(5)))
            .max_redirects(0).build().into();
        // Marks start somewhere new each time, so two songs never share one.
        let start = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64);
        Speakers { agent, rooms: Default::default(), owner: client.chars().filter(char::is_ascii_alphanumeric).take(12).collect(), asked: Default::default(), plays: Default::default(), modes: Mutex::new(crate::read(&file).unwrap_or_default()), file, editing: Default::default(), key: Default::default(), count: AtomicU64::new(start), along: Default::default(), changes: Default::default() }
    }

    /// Another server's songs have the same numbers, and its own key.
    pub fn forget(&self) {
        self.plays.lock().unwrap().clear();
        *self.key.lock().unwrap() = None;
    }

    /// The song this is the address of, when it was sent from here.
    fn mine(&self, link: &str) -> Option<Mark> { Mark::read(link).filter(|m| m.owner == self.owner) }

    fn ask(&self, base: &str, service: &str, action: &str, args: &str) -> Result<String> {
        let (path, first) = match service {
            "ZoneGroupTopology" => ("/ZoneGroupTopology/Control".into(), "<InstanceID>0</InstanceID>"),
            LISTS => (format!("/MediaServer/{service}/Control"), ""),
            _ => (format!("/MediaRenderer/{service}/Control"), "<InstanceID>0</InstanceID>"),
        };
        let body = format!("<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:{action} xmlns:u=\"urn:schemas-upnp-org:service:{service}:1\">{first}{args}</u:{action}></s:Body></s:Envelope>");
        self.agent.post(format!("{base}{path}"))
            .header("Content-Type", "text/xml; charset=\"utf-8\"")
            .header("SOAPACTION", format!("\"urn:schemas-upnp-org:service:{service}:1#{action}\""))
            .send(body)
            .map_err(|e| if matches!(e, ureq::Error::StatusCode(_)) { "refused" } else { "no-speaker" })?
            .body_mut().read_to_string().map_err(|_| "no-speaker".into())
    }

    fn room(&self, id: &str) -> Result<Room> {
        self.rooms.read().unwrap().get(id).cloned().ok_or_else(|| "no-speaker".into())
    }

    pub fn volume(&self, id: &str) -> Result<u8> {
        let x = self.ask(&self.room(id)?.base, SOUND, "GetVolume", MAIN)?;
        tag(&x, "CurrentVolume").and_then(|v| v.parse().ok()).ok_or_else(|| "refused".into())
    }

    pub fn set_volume(&self, id: &str, to: u8) -> Result<()> {
        self.ask(&self.room(id)?.base, SOUND, "SetVolume", &format!("{MAIN}<DesiredVolume>{}</DesiredVolume>", to.min(100))).map(drop)
    }

    /// Looks for rooms. The ones already known are asked first, and the network only when none of them answers.
    pub fn find(&self, at: Option<&[String]>) -> Vec<Room> {
        let from = |l: &[String]| l.iter().find_map(|b| self.ask(b, "ZoneGroupTopology", "GetZoneGroupState", "").ok().map(|x| rooms(&x)).filter(|r| !r.is_empty()));
        let change = self.changes.load(Ordering::SeqCst);
        let known: Vec<String> = self.rooms.read().unwrap().values().map(|r| r.base.clone()).collect();
        let mut l = from(&known).or_else(|| from(&stand_ins().unwrap_or_else(|| at.map_or_else(listen, |l| l.iter().filter_map(|p| base(p)).collect())))).unwrap_or_default();
        // One that was taken out in the Sonos app isn't ours to stop any more.
        // One that plays the song by itself has taken over from the first, which `heir` sorts out.
        let was: Vec<(String, String)> = self.along.lock().unwrap().iter().flat_map(|(l, w)| w.iter().map(|m| (l.clone(), m.clone()))).collect();
        let gone: Vec<String> = was.into_iter().filter(|(lead, m)| !l.iter().any(|r| r.id == *m && r.lead.as_ref() == Some(lead)))
            .map(|x| x.1).filter(|m| !self.raw(m).is_ok_and(|n| self.mine(&n.link).is_some())).collect();
        let mut along = self.along.lock().unwrap();
        if !l.is_empty() && change == self.changes.load(Ordering::SeqCst) {
            for w in along.values_mut() { w.retain(|m| !gone.contains(m)) }
        }
        drop(along);
        *self.rooms.write().unwrap() = l.iter().map(|r| (r.id.clone(), r.clone())).collect();
        thread::scope(|s| for r in &mut l { s.spawn(|| r.volume = self.volume(&r.id).ok()); });
        l
    }

    /// The server's temporary key. A new one every hour, so what's in an old address isn't handed out again.
    fn key(&self, c: &Client, s: &Server) -> Result<String> {
        let mut k = self.key.lock().unwrap();
        if let Some((at, server, key)) = &*k && *server == s.id && at.elapsed() < Duration::from_secs(3600) { return Ok(key.clone()) }
        let new = c.temporary_key(s)?;
        *k = Some((Instant::now(), s.id.clone(), new.clone()));
        Ok(new)
    }

    /// A song's address and description.
    fn link(&self, c: &Client, s: &Server, song: &Song, at: f64, own: bool) -> Result<(String, String, Mark)> {
        if !(s.url.starts_with("https://") || s.url.starts_with("http://127.0.0.1:") && stand_ins().is_some()) { return Err("no-key".into()) }
        if !song.fits() { return Err("bad part".into()) }
        let key = self.key(c, s)?;
        let m = Mark { owner: self.owner.clone(), count: self.count.fetch_add(1, Ordering::Relaxed), item: song.item, track: song.id.clone(), from: if own { 0 } else { at.max(0.0) as u64 } };
        let mark = m.text();
        let (path, kind) = if own {
            (format!("{}{}", song.part, if song.part.contains('?') { "&" } else { "?" }), "audio/flac")
        } else {
            (c.converted(&song.id, at.max(0.0), &mark), "audio/mpeg")
        };
        let link = format!("{}{path}mark={mark}&X-Plex-Token={key}", s.url);
        let about = format!(
            "<DIDL-Lite xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\"><item id=\"1\" parentID=\"0\" restricted=\"1\"><dc:title>{}</dc:title><dc:creator>{}</dc:creator><upnp:album>{}</upnp:album><upnp:class>object.item.audioItem.musicTrack</upnp:class><res protocolInfo=\"http-get:*:{kind}:*\">{}</res></item></DIDL-Lite>",
            safe(&song.title), safe(&song.artist), safe(&song.album), safe(&link)
        );
        Ok((safe(&link), safe(&about), m))
    }

    fn own(&self, c: &Client, s: &Server, track: &str) -> Result<bool> {
        if let Some(k) = self.plays.lock().unwrap().get(track) { return Ok(*k) }
        let k = c.sonos_plays(s, track)?;
        self.plays.lock().unwrap().insert(track.into(), k);
        Ok(k)
    }

    // The queue on the speaker. Songs go after whatever is in it already, and only ours are ever taken out.

    /// The songs in it from a place on, counted from 0: ours, or None for someone else's. It stops after `most`.
    fn listed(&self, b: &str, from: usize, most: usize) -> Result<Vec<Option<Mark>>> {
        let mut l = Vec::new();
        while l.len() < most {
            let x = self.ask(b, LISTS, "Browse", &format!("<ObjectID>Q:0</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag><Filter>dc:title,res</Filter><StartingIndex>{}</StartingIndex><RequestedCount>{}</RequestedCount><SortCriteria></SortCriteria>", from + l.len(), (most - l.len()).min(200)))?;
            let page = plain(tag(&x, "Result").unwrap_or(""));
            let new: Vec<_> = page.split("<item ").skip(1).map(|i| self.mine(i)).collect();
            let all: usize = tag(&x, "TotalMatches").and_then(|n| n.parse().ok()).unwrap_or(0);
            if new.is_empty() { break }
            l.extend(new);
            if from + l.len() >= all { break }
        }
        Ok(l)
    }

    fn remove(&self, b: &str, first: usize, count: usize) -> Result<()> {
        if count == 0 { return Ok(()) }
        self.ask(b, PLAY, "RemoveTrackRangeFromQueue", &format!("<UpdateID>0</UpdateID><StartingIndex>{first}</StartingIndex><NumberOfTracks>{count}</NumberOfTracks>")).map(drop)
    }

    fn remember(&self) { let _ = crate::save(&self.file, &*self.modes.lock().unwrap()); }

    /// Takes every song of ours out, and puts back how the room's queue was set to play.
    fn purge(&self, id: &str, b: &str) -> Result<()> {
        let _one = self.editing.lock().unwrap();
        let l = self.listed(b, 0, usize::MAX)?;
        // From the back, so the places in front stay right.
        let mut end = l.len();
        while end > 0 {
            if l[end - 1].is_none() { end -= 1; continue }
            let start = l[..end].iter().rposition(Option::is_none).map_or(0, |i| i + 1);
            self.remove(b, start + 1, end - start)?;
            end = start;
        }
        let mode = self.modes.lock().unwrap().remove(id);
        if let Some(m) = mode { self.remember(); let _ = self.ask(b, PLAY, "SetPlayMode", &format!("<NewPlayMode>{m}</NewPlayMode>")); }
        Ok(())
    }

    /// Puts a song right after the one of ours that's on, or at the end of the queue, and goes to it.
    fn place(&self, id: &str, b: &str, link: &str, about: &str) -> Result<()> {
        let _one = self.editing.lock().unwrap();
        let queue = format!("x-rincon-queue:{id}#0");
        let there = plain(tag(&self.ask(b, PLAY, "GetMediaInfo", "")?, "CurrentURI").unwrap_or("")) == queue;
        let now = self.raw(id)?;
        let after = if there && self.mine(&now.link).is_some() { now.place + 1 } else { 0 };
        let x = self.ask(b, PLAY, "AddURIToQueue", &format!("<EnqueuedURI>{link}</EnqueuedURI><EnqueuedURIMetaData>{about}</EnqueuedURIMetaData><DesiredFirstTrackNumberEnqueued>{after}</DesiredFirstTrackNumberEnqueued><EnqueueAsNext>0</EnqueueAsNext>"))?;
        let at: usize = tag(&x, "FirstTrackNumberEnqueued").and_then(|n| n.parse().ok()).ok_or("refused")?;
        if !there { self.ask(b, PLAY, "SetAVTransportURI", &format!("<CurrentURI>{queue}</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>"))?; }
        // Shuffled or repeating, it wouldn't follow the app's list.
        if let Ok(x) = self.ask(b, PLAY, "GetTransportSettings", "") && let Some(m) = tag(&x, "PlayMode").filter(|m| *m != "NORMAL" && m.bytes().all(|b| b.is_ascii_uppercase() || b == b'_'))
            && self.ask(b, PLAY, "SetPlayMode", "<NewPlayMode>NORMAL</NewPlayMode>").is_ok() {
            self.modes.lock().unwrap().entry(id.into()).or_insert(m.into());
            self.remember();
        }
        self.ask(b, PLAY, "Seek", &format!("<Unit>TRACK_NR</Unit><Target>{at}</Target>")).map(drop)
    }

    /// Makes what follows in the room the same as the app's list, so it plays on by itself. Only what's different is changed.
    /// A long list takes a few goes, so pausing never has to wait for it. The answer is whether there's more to do.
    pub fn fill(&self, c: &Client, s: &Server, id: &str, songs: &[Song]) -> Result<bool> {
        const GO: usize = 16;
        let begun = Instant::now();
        let b = self.room(id)?.base;
        let _one = self.editing.lock().unwrap();
        let now = self.raw(id)?;
        let on = self.mine(&now.link).filter(|_| now.place > 0).ok_or("refused")?;
        let songs: Vec<&Song> = songs.iter().filter(|s| s.fits()).collect();
        let l = self.listed(&b, now.place - 1, songs.len() + 200)?;
        if l.first() != Some(&Some(on)) { return Err("refused".into()) }
        // Up to the first song someone else put there. A converted one that starts partway isn't the same song.
        let have: Vec<u64> = l[1..].iter().map_while(|m| m.as_ref()).map(|m| if m.from == 0 { m.item } else { u64::MAX }).collect();
        let want: Vec<u64> = songs.iter().map(|s| s.item).collect();
        let (front, back) = same(&have, &want);
        let new = &songs[front..want.len() - back];
        let mut done = 0;
        for l in new.chunks(GO) {
            if done > 0 && begun.elapsed() > Duration::from_millis(500) { return Ok(true) }
            // One the server doesn't know about is sent as it is, and the speaker passes over it.
            let own: Vec<bool> = thread::scope(|t| l.iter().map(|x| t.spawn(|| self.own(c, s, &x.id).unwrap_or(true))).collect::<Vec<_>>().into_iter().map(|h| h.join().unwrap_or(true)).collect());
            let links = l.iter().zip(own).map(|(x, own)| self.link(c, s, x, 0.0, own)).collect::<Result<Vec<_>>>()?;
            let join = |f: fn(&(String, String, Mark)) -> &str| links.iter().map(f).collect::<Vec<_>>().join(" ");
            self.ask(&b, PLAY, "AddMultipleURIsToQueue", &format!(
                "<UpdateID>0</UpdateID><NumberOfURIs>{}</NumberOfURIs><EnqueuedURIs>{}</EnqueuedURIs><EnqueuedURIsMetaData>{}</EnqueuedURIsMetaData><ContainerURI></ContainerURI><ContainerMetaData></ContainerMetaData><DesiredFirstTrackNumberEnqueued>{}</DesiredFirstTrackNumberEnqueued><EnqueueAsNext>0</EnqueueAsNext>",
                l.len(), join(|x| &x.0), join(|x| &x.1), now.place + 1 + front + done))?;
            done += l.len();
        }
        // The old ones go last, so there's always something to play.
        self.remove(&b, now.place + 1 + front + done, have.len() - front - back)?;
        Ok(false)
    }

    /// A second room plays along with the first. Sonos keeps them in step, and the first carries on without a break.
    pub fn join(&self, id: &str, with: &str) -> Result<()> {
        let r = self.room(with)?;
        if r.joined { let _ = self.alone(&r.base); }
        self.ask(&r.base, PLAY, "SetAVTransportURI", &format!("<CurrentURI>x-rincon:{}</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>", safe(id)))?;
        self.changes.fetch_add(1, Ordering::SeqCst);
        let mut along = self.along.lock().unwrap();
        let w = along.entry(id.into()).or_default();
        if !w.iter().any(|m| m == with) { w.push(with.into()) }
        Ok(())
    }

    /// Takes a room out again. It goes quiet, and the others carry on.
    pub fn part(&self, id: &str, with: &str) -> Result<()> {
        let b = self.room(with)?.base;
        self.alone(&b)?;
        self.changes.fetch_add(1, Ordering::SeqCst);
        if let Some(w) = self.along.lock().unwrap().get_mut(id) { w.retain(|m| m != with) }
        self.clear(with, &b)
    }

    /// The address with the key doesn't stay on a speaker, not even one that keeps what it was playing.
    fn clear(&self, id: &str, b: &str) -> Result<()> {
        let ours = || self.raw(id).is_ok_and(|n| self.mine(&n.link).is_some());
        if ours() { let _ = self.ask(b, PLAY, "Stop", ""); }
        let done = self.purge(id, b);
        if ours() { self.empty(b)?; }
        done
    }

    /// The first room leaves, and one that plays along takes over for the rest. Sonos passes the song on itself, so it doesn't skip.
    pub fn hand(&self, id: &str, to: &str) -> Result<()> {
        let b = self.room(id)?.base;
        let along = self.along.lock().unwrap().get(id).cloned().unwrap_or_default();
        if !along.iter().any(|m| m == to) { return Err("refused".into()) }
        // A song the server converts is one stream, which another room can't pick up partway. Sonos goes on to the next song instead.
        if converts(&self.raw(id)?.link) { return Err("refused".into()) }
        self.ask(&b, PLAY, "DelegateGroupCoordinationTo", &format!("<NewCoordinator>{}</NewCoordinator><RejoinGroup>0</RejoinGroup><ClearSource>0</ClearSource>", safe(to)))?;
        let start = Instant::now();
        while !self.raw(to).is_ok_and(|n| n.state == "playing" && self.mine(&n.link).is_some()) {
            if start.elapsed() > Duration::from_secs(3) { return Err("refused".into()) }
            thread::sleep(Duration::from_millis(60));
        }
        self.pass(id, to, along);
        self.changes.fetch_add(1, Ordering::SeqCst);
        // The music is safe by now, so this can't fail the whole thing.
        let _ = self.clear(id, &b);
        Ok(())
    }

    /// The songs and the other rooms belong to another first room now.
    fn pass(&self, id: &str, to: &str, along: Vec<String>) {
        let mut asked = self.asked.lock().unwrap();
        let song = asked.remove(id).unwrap_or_default();
        asked.insert(to.into(), song);
        drop(asked);
        let mut all = self.along.lock().unwrap();
        all.remove(id);
        all.insert(to.into(), along.into_iter().filter(|x| x != to).collect());
    }

    fn alone(&self, b: &str) -> Result<()> { self.ask(b, PLAY, "BecomeCoordinatorOfStandaloneGroup", "").map(drop) }
    fn empty(&self, b: &str) -> Result<()> { self.ask(b, PLAY, "SetAVTransportURI", "<CurrentURI></CurrentURI><CurrentURIMetaData></CurrentURIMetaData>").map(drop) }

    /// Plays a song in a room and the ones playing along, from a given second. When it's `moving`, the song carries on elsewhere meanwhile,
    /// so the room is loaded in silence and only heard once it's level with it.
    pub fn play(&self, c: &Client, s: &Server, id: &str, song: &Song, at: f64, moving: bool) -> Result<()> {
        let begun = Instant::now();
        // Where the song is by now, or will be a little later.
        let due = |ahead: f64| if moving { at + begun.elapsed().as_secs_f64() + ahead } else { at };
        let room = self.room(id)?;
        let own = self.own(c, s, &song.id)?;
        let (link, about, mark) = self.link(c, s, song, due(2.5), own)?;
        let b = &room.base;
        // A room that was playing along starts out on its own.
        let lead = self.along.lock().unwrap().iter().find(|(l, w)| *l != id && w.iter().any(|m| m == id)).map(|(l, _)| l.clone());
        if let Some(l) = &lead { self.part(l, id)? } else if room.joined && !self.asked.lock().unwrap().contains_key(id) {
            self.alone(b)?;
            if let Some(r) = self.rooms.write().unwrap().get_mut(id) { r.joined = false }
        }
        let mark = mark.text();
        self.asked.lock().unwrap().insert(id.into(), mark.clone());
        // A converted song already starts where it should.
        if !moving && (!own || at < 1.0) { return self.place(id, b, &link, &about).and_then(|()| self.resume(id)) }
        // Some speakers only jump once they're playing. It stays quiet until it's there, so the song's start isn't heard.
        let mut all = vec![b.clone()];
        all.extend(self.along.lock().unwrap().get(id).into_iter().flatten().filter_map(|m| self.room(m).ok()).map(|r| r.base));
        all.retain(|b| self.ask(b, SOUND, "GetMute", MAIN).is_ok_and(|x| tag(&x, "CurrentMute") == Some("0"))
            && self.ask(b, SOUND, "SetMute", &format!("{MAIN}<DesiredMute>1</DesiredMute>")).is_ok());
        let done = self.place(id, b, &link, &about).and_then(|()| {
            if own { let _ = self.jump(b, due(2.5)); }
            self.resume(id)
        }).and_then(|()| self.arrive(id, b, &mark, !own, moving, due));
        // Every room gets its sound back, even when one of them doesn't answer.
        let loud: Vec<_> = all.iter().map(|b| crate::again(|| self.ask(b, SOUND, "SetMute", &format!("{MAIN}<DesiredMute>0</DesiredMute>")))).collect();
        if let Some(Err(e)) = loud.into_iter().next() { return Err(e) }
        done
    }

    fn jump(&self, b: &str, to: f64) -> Result<()> {
        self.ask(b, PLAY, "Seek", &format!("<Unit>REL_TIME</Unit><Target>{}</Target>", clock(to.round()))).map(drop)
    }

    fn arrive(&self, id: &str, b: &str, mark: &str, converted: bool, moving: bool, due: impl Fn(f64) -> f64) -> Result<()> {
        let (start, mut jumps) = (Instant::now(), 0);
        while start.elapsed() < Duration::from_secs(10) {
            // It was let go of while it was getting ready.
            if self.asked.lock().unwrap().get(id).is_none_or(|m| m != mark) { return Err("refused".into()) }
            let Now { state, at, link, .. } = self.raw(id)?;
            if state == "playing" && link.contains(mark) {
                if converted { return Ok(()) }
                // It answers in whole seconds, so it's half a second further on average.
                let off = at + 0.5 - due(0.0);
                let there = if moving { off.abs() <= 1.0 } else { off >= -2.0 };
                if there || jumps == 3 { return Ok(()) }
                if at > 0.0 || moving {
                    jumps += 1;
                    self.jump(b, due(0.6))?;
                    thread::sleep(Duration::from_millis(150));
                }
            }
            thread::sleep(Duration::from_millis(100));
        }
        // It never started, or never got there.
        if moving { Err("refused".into()) } else { Ok(()) }
    }

    pub fn resume(&self, id: &str) -> Result<()> { self.ask(&self.room(id)?.base, PLAY, "Play", "<Speed>1</Speed>").map(drop) }
    pub fn pause(&self, id: &str) -> Result<()> { self.ask(&self.room(id)?.base, PLAY, "Pause", "").map(drop) }

    /// Jumps in the playing song. One the server converts has to be sent again from there, and that's what `refused` means.
    pub fn seek(&self, id: &str, to: f64) -> Result<()> {
        if converts(&self.raw(id)?.link) { return Err("refused".into()) }
        self.jump(&self.room(id)?.base, to)
    }

    /// Stops the room, and those that joined it, if it's still playing something from here. Takes the address with the key off it.
    pub fn leave(&self, id: &str) -> Result<()> {
        let s = self.state(id)?;
        if let Some(m) = s.lead { return self.leave(&m) }
        self.asked.lock().unwrap().remove(id);
        let along = self.along.lock().unwrap().remove(id).unwrap_or_default();
        let b = self.room(id)?.base;
        // Songs still waiting in its queue go too, but what someone else is playing carries on.
        if s.other { return self.purge(id, &b) }
        let _ = self.ask(&b, PLAY, "Stop", "");
        let done = self.clear(id, &b);
        for m in along { let _ = self.part(id, &m); }
        done
    }

    /// A room that's still on a song from here, from before the app was closed. The ones playing along are remembered again.
    pub fn found(&self) -> Option<Found> {
        let all: Vec<Room> = self.rooms.read().unwrap().values().cloned().collect();
        let (r, n, m) = all.iter().filter(|r| r.lead.is_none()).filter_map(|r| {
            let n = self.raw(&r.id).ok()?;
            let m = self.mine(&n.link)?;
            Some((r, n, m))
        }).min_by_key(|(_, n, _)| n.state == "stopped")?;
        self.asked.lock().unwrap().insert(r.id.clone(), m.text());
        self.along.lock().unwrap().insert(r.id.clone(), all.iter().filter(|x| x.lead.as_ref() == Some(&r.id)).map(|x| x.id.clone()).collect());
        Some(Found { room: r.clone(), now: self.told(n) })
    }

    fn raw(&self, id: &str) -> Result<Now> {
        let b = self.room(id)?.base;
        let (t, p) = (self.ask(&b, PLAY, "GetTransportInfo", "")?, self.ask(&b, PLAY, "GetPositionInfo", "")?);
        let state = match tag(&t, "CurrentTransportState") { Some("PLAYING") => "playing", Some("PAUSED_PLAYBACK") => "paused", Some("TRANSITIONING") => "moving", _ => "stopped" };
        Ok(Now { state, at: seconds(tag(&p, "RelTime").unwrap_or("")), link: plain(tag(&p, "TrackURI").unwrap_or("")), place: tag(&p, "Track").and_then(|n| n.parse().ok()).unwrap_or(0) })
    }

    pub fn state(&self, id: &str) -> Result<State> {
        let n = self.raw(id)?;
        // Taken out in the Sonos app, a real speaker stops but keeps the song's address, so stopping is what counts.
        if (n.link.is_empty() || n.state == "stopped") && let Some(m) = self.heir(id) {
            return self.state(&m).map(|s| State { lead: Some(m), ..s });
        }
        Ok(self.told(n))
    }

    fn told(&self, n: Now) -> State {
        let m = self.mine(&n.link);
        State { state: n.state, place: n.place, other: m.is_none() && !n.link.is_empty(), at: n.at + m.as_ref().map_or(0.0, |m| m.from as f64), item: m.as_ref().map(|m| m.item), track: m.map(|m| m.track), lead: None }
    }

    /// A room that joined this one and now plays its song by itself. It takes over the songs and the others.
    fn heir(&self, id: &str) -> Option<String> {
        let along = self.along.lock().unwrap().get(id).cloned().filter(|w| !w.is_empty())?;
        let find = || along.iter().find(|m| self.raw(m).is_ok_and(|n| self.mine(&n.link).is_some())).cloned();
        // The first room stops a moment before the other one takes over.
        let m = (0..3).find_map(|i| {
            if i > 0 { thread::sleep(Duration::from_millis(250)) }
            find()
        })?;
        self.pass(id, &m, along);
        if let Ok(r) = self.room(id) { let _ = self.clear(id, &r.base); }
        Some(m)
    }
}

/// Addresses already tried, without repeats.
pub fn once(l: impl IntoIterator<Item = String>) -> Vec<String> {
    let mut seen = HashSet::new();
    l.into_iter().filter(|u| seen.insert(u.clone())).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_rooms_and_leaves_out_hidden_speakers() {
        let x = "<ZoneGroupState>&lt;ZoneGroupState&gt;&lt;ZoneGroups&gt;&lt;ZoneGroup Coordinator=\"A\" ID=\"A:1\"&gt;&lt;ZoneGroupMember UUID=\"A\" Location=\"http://192.168.1.9:1400/xml/device_description.xml\" ZoneName=\"Mum &amp;amp; Dad\"/&gt;&lt;/ZoneGroup&gt;&lt;ZoneGroup Coordinator=\"B\" ID=\"B:2\"&gt;&lt;ZoneGroupMember UUID=\"B\" Location=\"http://192.168.1.8:1400/xml/device_description.xml\" ZoneName=\"Den\"&gt;&lt;Satellite UUID=\"S\" Location=\"http://192.168.1.7:1400/x\" ZoneName=\"Den\" Invisible=\"1\"/&gt;&lt;/ZoneGroupMember&gt;&lt;ZoneGroupMember UUID=\"C\" Location=\"http://192.168.1.6:1400/x\" ZoneName=\"Den\" Invisible=\"1\"/&gt;&lt;/ZoneGroup&gt;&lt;/ZoneGroups&gt;&lt;/ZoneGroupState&gt;</ZoneGroupState>";
        let l = rooms(x);
        assert_eq!(l.iter().map(|r| (r.id.as_str(), r.name.as_str(), r.joined)).collect::<Vec<_>>(), [("B", "Den", false), ("A", "Mum & Dad", false)]);
        let one = |id: &str| format!("&lt;ZoneGroupMember UUID=\"{id}\" Location=\"http://192.168.1.9:1400/x\" ZoneName=\"{id}\"/&gt;");
        let l = rooms(&format!("<ZoneGroupState>&lt;ZoneGroup Coordinator=\"B\" ID=\"B:1\"&gt;{}{}&lt;/ZoneGroup&gt;</ZoneGroupState>", one("A"), one("B")));
        assert_eq!(l.iter().map(|r| (r.id.as_str(), r.lead.as_deref())).collect::<Vec<_>>(), [("A", Some("B")), ("B", None)]);
    }

    #[test]
    fn only_talks_to_speakers_at_home() {
        assert_eq!(base("http://192.168.1.9:1400/xml/x.xml").as_deref(), Some("http://192.168.1.9:1400"));
        for bad in ["http://8.8.8.8:1400/x", "http://192.168.1.9:80/x", "https://192.168.1.9:1400/x", "http://192.168.1.9.evil.com:1400/x", "http://evil.com@192.168.1.9:1400/x", "http://127.0.0.1:1400/x"] {
            assert_eq!(base(bad), None, "{bad}");
        }
    }

    #[test]
    fn knows_its_own_songs_again() {
        let m = Mark { owner: "abc".into(), count: 7, item: 42, track: "901".into(), from: 50 };
        let s = Speakers::new("a-b-c", Path::new(""));
        assert_eq!(s.mine(&format!("http://x/f.mp3?a=1&mark={}&X-Plex-Token=k", m.text())), Some(m.clone()));
        assert_eq!(Speakers::new("other", Path::new("")).mine(&format!("http://x/f.mp3?mark={}&X-Plex-Token=k", m.text())), None);
        for bad in ["", "http://x/f.mp3", "http://x/?mark=tt1766", "http://x/?mark=ttabc.7.42.901.50.1&"] { assert_eq!(s.mine(bad), None, "{bad}"); }
    }

    #[test]
    fn changes_only_what_is_different_in_the_queue() {
        for (have, want, expect) in [
            (vec![1, 2, 3], vec![1, 2, 3], (3, 0)), (vec![1, 2, 3], vec![9, 1, 2, 3], (0, 3)), (vec![1, 2, 3], vec![1, 3], (1, 1)),
            (vec![], vec![1, 2], (0, 0)), (vec![1, 1, 1], vec![1, 1], (2, 0)), (vec![1, 2, 3, 4], vec![1, 3, 2, 4], (1, 1)),
        ] { assert_eq!(same(&have, &want), expect, "{have:?} {want:?}"); }
    }

    #[test]
    fn reads_and_writes_times() {
        assert_eq!((seconds("0:01:30"), seconds("NOT_IMPLEMENTED"), seconds("")), (90.0, 0.0, 0.0));
        assert_eq!((clock(90.7), clock(3725.0)), ("0:01:30".into(), "1:02:05".into()));
    }
}
