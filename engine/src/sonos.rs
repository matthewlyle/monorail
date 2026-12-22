//! Playing on Sonos speakers. They're told what to do over the home network, and fetch each song from the Plex server themselves.
//! A speaker can only take a key inside the address, so it gets a temporary one the server made. Without that, nothing is sent.
use crate::plex::{Client, Result, Server};
use serde::{Deserialize, Serialize};
use std::{collections::{HashMap, HashSet}, net::{Ipv4Addr, UdpSocket}, sync::{Mutex, RwLock, atomic::{AtomicU64, Ordering}}, thread, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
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
    /// Something is loaded that wasn't sent from here.
    pub other: bool,
    pub at: f64,
    /// The first room was taken out in the Sonos app, and this one carries on for it.
    pub lead: Option<String>,
}

#[derive(Deserialize)]
pub struct Song {
    pub id: String,
    pub part: String,
    pub title: String,
    pub artist: String,
    pub album: String,
}

/// A song a speaker was given. `mark` is in its address, so it can be recognised later.
struct Sent { mark: String, track: String, from: f64, converted: bool }

pub struct Speakers {
    agent: Agent,
    rooms: RwLock<HashMap<String, Room>>,
    sent: Mutex<HashMap<String, Vec<Sent>>>,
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

impl Default for Speakers {
    fn default() -> Self {
        let agent = Agent::config_builder()
            .timeout_connect(Some(Duration::from_secs(2)))
            .timeout_global(Some(Duration::from_secs(5)))
            .max_redirects(0).build().into();
        // Marks start somewhere new each time, so a song sent before a restart isn't taken for one of these.
        let start = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64);
        Speakers { agent, rooms: Default::default(), sent: Default::default(), key: Default::default(), count: AtomicU64::new(start), along: Default::default(), changes: Default::default() }
    }
}

const PLAY: &str = "AVTransport";
const SOUND: &str = "RenderingControl";
const MAIN: &str = "<Channel>Master</Channel>";

impl Speakers {
    fn ask(&self, base: &str, service: &str, action: &str, args: &str) -> Result<String> {
        let path = if service == "ZoneGroupTopology" { "/ZoneGroupTopology/Control".into() } else { format!("/MediaRenderer/{service}/Control") };
        let body = format!("<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:{action} xmlns:u=\"urn:schemas-upnp-org:service:{service}:1\"><InstanceID>0</InstanceID>{args}</u:{action}></s:Body></s:Envelope>");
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
    pub fn find(&self) -> Vec<Room> {
        let from = |l: &[String]| l.iter().find_map(|b| self.ask(b, "ZoneGroupTopology", "GetZoneGroupState", "").ok().map(|x| rooms(&x)).filter(|r| !r.is_empty()));
        let change = self.changes.load(Ordering::SeqCst);
        let known: Vec<String> = self.rooms.read().unwrap().values().map(|r| r.base.clone()).collect();
        let mut l = from(&known).or_else(|| from(&stand_ins().unwrap_or_else(listen))).unwrap_or_default();
        // One that was taken out in the Sonos app isn't ours to stop any more.
        // One that plays the song by itself has taken over from the first, which `heir` sorts out.
        let was: Vec<(String, String)> = self.along.lock().unwrap().iter().flat_map(|(l, w)| w.iter().map(|m| (l.clone(), m.clone()))).collect();
        let gone: Vec<String> = was.into_iter().filter(|(lead, m)| !l.iter().any(|r| r.id == *m && r.lead.as_ref() == Some(lead)))
            .map(|x| x.1).filter(|m| !self.raw(m).is_ok_and(|r| r.2.contains("mark=tt"))).collect();
        let mut along = self.along.lock().unwrap();
        if !l.is_empty() && change == self.changes.load(Ordering::SeqCst) {
            for w in along.values_mut() { w.retain(|m| !gone.contains(m)) }
        }
        drop(along);
        *self.rooms.write().unwrap() = l.iter().map(|r| (r.id.clone(), r.clone())).collect();
        thread::scope(|s| for r in &mut l { s.spawn(|| r.volume = self.volume(&r.id).ok()); });
        l
    }

    /// The server's temporary key. A new one every hour, so an old song's address soon stops working.
    fn key(&self, c: &Client, s: &Server) -> Result<String> {
        let mut k = self.key.lock().unwrap();
        if let Some((at, server, key)) = &*k && *server == s.id && at.elapsed() < Duration::from_secs(3600) { return Ok(key.clone()) }
        let new = c.temporary_key(s)?;
        *k = Some((Instant::now(), s.id.clone(), new.clone()));
        Ok(new)
    }

    /// A song's address and description, and the second its sound starts from.
    fn link(&self, c: &Client, s: &Server, song: &Song, at: f64) -> Result<(String, String, Sent)> {
        if !(s.url.starts_with("https://") || s.url.starts_with("http://127.0.0.1:") && stand_ins().is_some()) { return Err("no-key".into()) }
        if !song.part.starts_with('/') || !song.id.bytes().all(|b| b.is_ascii_digit()) { return Err("bad part".into()) }
        let (key, mark) = (self.key(c, s)?, format!("tt{}", self.count.fetch_add(1, Ordering::Relaxed)));
        let own = c.sonos_plays(s, &song.id)?;
        let (path, kind, from) = if own {
            (format!("{}{}", song.part, if song.part.contains('?') { "&" } else { "?" }), "audio/flac", 0.0)
        } else {
            (c.converted(&song.id, at, &mark), "audio/mpeg", at.floor())
        };
        let link = format!("{}{path}mark={mark}&X-Plex-Token={key}", s.url);
        let about = format!(
            "<DIDL-Lite xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\"><item id=\"1\" parentID=\"0\" restricted=\"1\"><dc:title>{}</dc:title><dc:creator>{}</dc:creator><upnp:album>{}</upnp:album><upnp:class>object.item.audioItem.musicTrack</upnp:class><res protocolInfo=\"http-get:*:{kind}:*\">{}</res></item></DIDL-Lite>",
            safe(&song.title), safe(&song.artist), safe(&song.album), safe(&link)
        );
        Ok((safe(&link), safe(&about), Sent { mark, track: song.id.clone(), from, converted: !own }))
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

    /// Some speakers keep what they were playing. The address with the key doesn't stay on it.
    fn clear(&self, id: &str, b: &str) -> Result<()> {
        if self.raw(id).is_ok_and(|r| r.2.contains("mark=tt")) {
            let _ = self.ask(b, PLAY, "Stop", "");
            self.empty(b)?;
        }
        Ok(())
    }

    /// The first room leaves, and one that plays along takes over for the rest. Sonos passes the song on itself, so it doesn't skip.
    pub fn hand(&self, id: &str, to: &str) -> Result<()> {
        let b = self.room(id)?.base;
        let along = self.along.lock().unwrap().get(id).cloned().unwrap_or_default();
        if !along.iter().any(|m| m == to) { return Err("refused".into()) }
        // A song the server converts is one stream, which another room can't pick up partway. Sonos goes on to the next song instead.
        if self.sent.lock().unwrap().get(id).and_then(|l| l.first()).is_some_and(|s| s.converted) { return Err("refused".into()) }
        self.ask(&b, PLAY, "DelegateGroupCoordinationTo", &format!("<NewCoordinator>{}</NewCoordinator><RejoinGroup>0</RejoinGroup><ClearSource>0</ClearSource>", safe(to)))?;
        let start = Instant::now();
        while !self.raw(to).is_ok_and(|r| r.0 == "playing" && r.2.contains("mark=tt")) {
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
        let songs = self.sent.lock().unwrap().remove(id).unwrap_or_default();
        self.sent.lock().unwrap().insert(to.into(), songs);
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
        let (link, about, sent) = self.link(c, s, song, due(2.5))?;
        let b = &room.base;
        // A room that was playing along starts out on its own.
        let lead = self.along.lock().unwrap().iter().find(|(l, w)| *l != id && w.iter().any(|m| m == id)).map(|(l, _)| l.clone());
        if let Some(l) = &lead { self.part(l, id)? } else if room.joined && !self.sent.lock().unwrap().contains_key(id) {
            self.alone(b)?;
            if let Some(r) = self.rooms.write().unwrap().get_mut(id) { r.joined = false }
        }
        let (converted, mark) = (sent.converted, sent.mark.clone());
        self.sent.lock().unwrap().insert(id.into(), vec![sent]);
        self.ask(b, PLAY, "SetAVTransportURI", &format!("<CurrentURI>{link}</CurrentURI><CurrentURIMetaData>{about}</CurrentURIMetaData>"))?;
        // A converted song already starts where it should.
        if !moving && (converted || at < 1.0) { return self.resume(id) }
        // Some speakers only jump once they're playing. It stays quiet until it's there, so the song's start isn't heard.
        if !converted { let _ = self.jump(b, due(2.5)); }
        let mut all = vec![b.clone()];
        all.extend(self.along.lock().unwrap().get(id).into_iter().flatten().filter_map(|m| self.room(m).ok()).map(|r| r.base));
        all.retain(|b| self.ask(b, SOUND, "GetMute", MAIN).is_ok_and(|x| tag(&x, "CurrentMute") == Some("0"))
            && self.ask(b, SOUND, "SetMute", &format!("{MAIN}<DesiredMute>1</DesiredMute>")).is_ok());
        let done = self.resume(id).and_then(|()| self.arrive(id, b, &mark, converted, moving, due));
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
            if self.sent.lock().unwrap().get(id).and_then(|l| l.first()).is_none_or(|s| s.mark != mark) { return Err("refused".into()) }
            let (state, at, _) = self.raw(id)?;
            if state == "playing" {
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

    /// Tells the room what follows, so it can load it and go straight on.
    pub fn next(&self, c: &Client, s: &Server, id: &str, song: Option<&Song>) -> Result<()> {
        let b = self.room(id)?.base;
        let (link, about) = match song {
            Some(song) => {
                let (l, a, sent) = self.link(c, s, song, 0.0)?;
                self.sent.lock().unwrap().entry(id.into()).or_default().push(sent);
                (l, a)
            }
            None => Default::default(),
        };
        self.ask(&b, PLAY, "SetNextAVTransportURI", &format!("<NextURI>{link}</NextURI><NextURIMetaData>{about}</NextURIMetaData>")).map(drop)
    }

    pub fn resume(&self, id: &str) -> Result<()> { self.ask(&self.room(id)?.base, PLAY, "Play", "<Speed>1</Speed>").map(drop) }
    pub fn pause(&self, id: &str) -> Result<()> { self.ask(&self.room(id)?.base, PLAY, "Pause", "").map(drop) }

    /// Jumps in the playing song. One the server converts has to be sent again from there, and that's what `refused` means.
    pub fn seek(&self, id: &str, to: f64) -> Result<()> {
        if self.sent.lock().unwrap().get(id).and_then(|l| l.first()).is_some_and(|s| s.converted) { return Err("refused".into()) }
        self.jump(&self.room(id)?.base, to)
    }

    /// Stops the room, and those that joined it, if it's still playing something from here. Takes the address with the key off it.
    pub fn leave(&self, id: &str) -> Result<()> {
        let s = self.state(id)?;
        if let Some(m) = s.lead { return self.leave(&m) }
        let ours = !s.other;
        self.sent.lock().unwrap().remove(id);
        let along = self.along.lock().unwrap().remove(id).unwrap_or_default();
        if !ours { return Ok(()) }
        let b = self.room(id)?.base;
        let _ = self.ask(&b, PLAY, "Stop", "");
        let done = self.empty(&b);
        for m in along { let _ = self.part(id, &m); }
        done
    }

    fn raw(&self, id: &str) -> Result<(&'static str, f64, String)> {
        let b = self.room(id)?.base;
        let (t, p) = (self.ask(&b, PLAY, "GetTransportInfo", "")?, self.ask(&b, PLAY, "GetPositionInfo", "")?);
        let state = match tag(&t, "CurrentTransportState") { Some("PLAYING") => "playing", Some("PAUSED_PLAYBACK") => "paused", Some("TRANSITIONING") => "moving", _ => "stopped" };
        Ok((state, seconds(tag(&p, "RelTime").unwrap_or("")), plain(tag(&p, "TrackURI").unwrap_or(""))))
    }

    pub fn state(&self, id: &str) -> Result<State> {
        let (state, at, link) = self.raw(id)?;
        // Taken out in the Sonos app, a real speaker stops but keeps the song's address, so stopping is what counts.
        if (link.is_empty() || state == "stopped") && let Some(m) = self.heir(id) {
            return self.state(&m).map(|s| State { lead: Some(m), ..s });
        }
        let mut all = self.sent.lock().unwrap();
        let sent = all.entry(id.into()).or_default();
        let which = sent.iter().position(|s| link.contains(&format!("mark={}&", s.mark)));
        // Once the next song plays, the one before it is done with.
        if let Some(i) = which { sent.drain(..i); }
        let s = which.and_then(|_| sent.first());
        Ok(State { state, track: s.map(|s| s.track.clone()), other: s.is_none() && !link.is_empty(), at: at + s.map_or(0.0, |s| s.from), lead: None })
    }

    /// A room that joined this one and now plays its song by itself. It takes over the songs and the others.
    fn heir(&self, id: &str) -> Option<String> {
        let along = self.along.lock().unwrap().get(id).cloned().filter(|w| !w.is_empty())?;
        let find = || along.iter().find(|m| self.raw(m).is_ok_and(|r| r.2.contains("mark=tt"))).cloned();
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
    fn reads_and_writes_times() {
        assert_eq!((seconds("0:01:30"), seconds("NOT_IMPLEMENTED"), seconds("")), (90.0, 0.0, 0.0));
        assert_eq!((clock(90.7), clock(3725.0)), ("0:01:30".into(), "1:02:05".into()));
    }
}
