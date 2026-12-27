use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::Value;
use crate::sonos::once;
use std::{collections::HashSet, sync::{atomic::{AtomicUsize, Ordering}, mpsc}, thread, time::{Duration, Instant}};
use ureq::Agent;

pub type Result<T> = std::result::Result<T, String>;

const PLEX_TV: &str = "https://plex.tv";
/// TheAudioDB's shared free key. It allows 30 questions a minute.
const AUDIO_DB: &str = "https://www.theaudiodb.com/api/v1/json/123";
const AUDIO_DB_PICTURES: [&str; 2] = ["https://r2.theaudiodb.com/", "https://www.theaudiodb.com/"];

#[derive(Clone)]
pub struct Client {
    agent: Agent,
    id: String,
}

/// A server and the credential for that server only. The account token never goes to a server.
#[derive(Clone, Serialize, Deserialize)]
pub struct Server {
    pub id: String,
    pub name: String,
    pub url: String,
    pub token: String,
    pub section: String,
    #[serde(default)]
    pub others: Vec<String>,
}

#[derive(Serialize)]
pub struct Pin {
    pub id: u64,
    pub code: String,
    pub url: String,
}

#[derive(Deserialize)]
struct PinReply {
    id: u64,
    code: String,
    #[serde(rename = "authToken")]
    token: Option<String>,
}

const PAGE: usize = 4000;

/// The server checks run against, instead of plex.tv and everything else.
fn test() -> Option<String> { std::env::var("TINYTUNES_TEST_SERVER").ok() }

fn plex_tv() -> String { test().map_or(PLEX_TV.into(), |b| b + "/plextv") }

#[derive(Debug)]
pub struct Music {
    pub section: String,
    pub title: String,
    pub albums: u64,
}

#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Resource {
    pub name: String,
    pub client_identifier: String,
    provides: String,
    pub owned: bool,
    access_token: Option<String>,
    #[serde(default)]
    connections: Vec<Connection>,
}

#[derive(Clone, Deserialize)]
struct Connection {
    uri: String,
    local: bool,
    relay: bool,
}

#[derive(Deserialize)]
struct Reply<T> {
    #[serde(rename = "MediaContainer")]
    container: Container<T>,
}

#[derive(Deserialize)]
struct Container<T> {
    #[serde(default = "Vec::new", rename = "Metadata")]
    metadata: Vec<T>,
    #[serde(default, rename = "totalSize")]
    total: u64,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Item {
    pub rating_key: String,
    pub title: String,
    pub title_sort: Option<String>,
    pub original_title: Option<String>,
    pub parent_rating_key: String,
    pub parent_title: String,
    pub grandparent_title: String,
    pub leaf_count: u32,
    pub parent_index: i64,
    /// Plex sends -1 for a song with no number.
    pub index: i64,
    pub year: Option<u32>,
    pub duration: Option<u64>,
    pub added_at: u64,
    pub last_viewed_at: Option<u64>,
    pub originally_available_at: Option<String>,
    pub thumb: Option<String>,
    pub art: Option<String>,
    pub view_count: u32,
    /// How many people have listened to a song, from Last.fm.
    pub rating_count: Value,
    pub user_rating: Value,
    pub last_rated_at: Value,
    pub updated_at: Value,
    pub smart: Value,
    /// Which of a playlist's songs this is, as the same one can be there twice.
    #[serde(rename = "playlistItemID")]
    pub playlist_item: Value,
    #[serde(rename = "Media")]
    pub media: Vec<Media>,
    #[serde(rename = "Genre")]
    pub genres: Vec<Tag>,
}

/// What Plex sends for an item is many times the size of what's kept, so each is cut down as it's read. A large library's songs
/// would take several gigabytes otherwise, and Android ends the app. One in a shape we don't expect has no item, only its key.
struct Loose(Option<String>, Option<Item>);
impl<'a> Deserialize<'a> for Loose {
    fn deserialize<D: serde::Deserializer<'a>>(d: D) -> std::result::Result<Self, D::Error> {
        let v = Value::deserialize(d)?;
        Ok(Loose(v["ratingKey"].as_str().map(Into::into), item(v)))
    }
}

impl Item { pub fn place(&self) -> String { self.playlist_item.as_u64().map_or_else(String::new, |n| n.to_string()) } }

#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Tag {
    pub tag: String,
}

#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Media {
    #[serde(rename = "audioCodec")]
    pub codec: String,
    pub bitrate: Option<u32>,
    #[serde(rename = "Part")]
    pub parts: Vec<Part>,
}

#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Part {
    pub key: String,
    pub size: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Play {
    pub server: String,
    pub track: String,
    pub ms: u64,
    pub at: u64,
}

pub struct Moment<'a> {
    pub track: &'a str,
    pub state: &'a str,
    pub at: u64,
    pub ms: u64,
    pub device: &'a str,
    pub play: &'a str,
}

/// What Plex's own apps send for a song played without a connection: it counts once, at the time it happened.
fn play_query(p: &Play) -> String {
    format!("key=%2Flibrary%2Fmetadata%2F{0}&ratingKey={0}&offline=1&state=stopped&time={1}&duration={1}&updatedAt={2}", p.track, p.ms, p.at)
}

/// Ids end up in file names and addresses, and Plex only makes them out of digits. Anything else is left out.
fn item(v: Value) -> Option<Item> {
    let digits = |s: &str| s.bytes().all(|b| b.is_ascii_digit());
    serde_json::from_value(v).ok().filter(|i: &Item| !i.rating_key.is_empty() && digits(&i.rating_key) && digits(&i.parent_rating_key))
}

fn escape(s: &str) -> String {
    s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}

fn songs(s: &Server, tracks: &[String]) -> String {
    escape(&format!("server://{}/com.plexapp.plugins.library/library/metadata/{}", s.id, tracks.join(",")))
}

fn tiers(l: &[Connection]) -> Vec<(u8, String)> {
    l.iter().map(|c| (if c.relay { 2 } else { !c.local as u8 }, c.uri.clone())).collect()
}

fn fail(e: ureq::Error) -> String {
    match e {
        ureq::Error::StatusCode(401) => "signed-out".into(),
        ureq::Error::StatusCode(c) => format!("status {c}"),
        ureq::Error::Json(e) => format!("bad reply: {e}"),
        ureq::Error::BodyExceedsLimit(_) => "reply too big".into(),
        _ => "unreachable".into(),
    }
}

impl Client {
    pub fn new(id: String) -> Self {
        let agent = Agent::config_builder()
            .timeout_connect(Some(Duration::from_secs(5)))
            .timeout_global(Some(Duration::from_secs(60)))
            // A redirect could carry the token to another host.
            .max_redirects(0)
            .build()
            .into();
        Client { agent, id }
    }

    pub fn played(&self, s: &Server, p: &Play) -> Result<()> {
        if !p.track.bytes().all(|b| b.is_ascii_digit()) { return Err("status 400".into()) }
        self.agent.get(format!("{}/:/timeline?{}", s.url, play_query(p)))
            .config().timeout_global(Some(Duration::from_secs(15))).build()
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", &s.token).call().map(drop).map_err(fail)
    }

    pub fn rate(&self, s: &Server, track: &str, stars: Option<f64>) -> Result<()> {
        if !track.bytes().all(|b| b.is_ascii_digit()) { return Err("status 400".into()) }
        self.agent.put(format!("{}/:/rate?identifier=com.plexapp.plugins.library&key={track}&rating={}", s.url, stars.unwrap_or(-1.0)))
            .config().timeout_global(Some(Duration::from_secs(15))).build()
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", &s.token).send_empty().map(drop).map_err(fail)
    }

    /// Shows a song on the server's dashboard. The answer is whether the server has ended it.
    pub fn live(&self, s: &Server, m: &Moment) -> Result<bool> {
        if !m.track.bytes().all(|b| b.is_ascii_digit()) { return Err("status 400".into()) }
        let mut r = self.agent.get(format!("{}/:/timeline?key=%2Flibrary%2Fmetadata%2F{1}&ratingKey={1}&state={2}&time={3}&duration={4}", s.url, m.track, m.state, m.at, m.ms))
            .config().timeout_global(Some(Duration::from_secs(10))).build()
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Version", env!("CARGO_PKG_VERSION")).header("X-Plex-Platform", if cfg!(target_os = "macos") { "macOS" } else if cfg!(target_os = "ios") { "iOS" } else { "Android" })
            .header("X-Plex-Playback-Session-Id", m.play).header("X-Plex-Playback-Id", m.play)
            .header("X-Plex-Token", &s.token);
        if !m.device.is_empty() { r = r.header("X-Plex-Device", m.device).header("X-Plex-Device-Name", m.device) }
        // An answer without anything in it is still a yes.
        let v: Value = r.call().map_err(fail)?.body_mut().read_json().unwrap_or_default();
        Ok(v["MediaContainer"].get("terminationCode").is_some())
    }

    fn get<T: DeserializeOwned>(&self, url: &str, token: Option<&str>) -> Result<T> {
        let mut r = self.agent.get(url).header("Accept", "application/json")
            .header("X-Plex-Client-Identifier", &self.id)
            .header("X-Plex-Product", "Monorail");
        if let Some(t) = token {
            r = r.header("X-Plex-Token", t);
        }
        r.call().map_err(fail)?.body_mut().with_config().limit(200 << 20).read_json().map_err(fail)
    }

    pub fn pin(&self, platform: &str) -> Result<Pin> {
        let r: PinReply = self.agent.post(format!("{}/api/v2/pins", plex_tv()))
            .header("Accept", "application/json")
            .header("X-Plex-Client-Identifier", &self.id)
            .header("X-Plex-Product", "Monorail")
            .send_form([("strong", "true")]).map_err(fail)?
            .body_mut().read_json().map_err(fail)?;
        let url = format!(
            "https://app.plex.tv/auth#?clientID={}&code={}&context%5Bdevice%5D%5Bproduct%5D=Monorail&context%5Bdevice%5D%5Bplatform%5D={platform}",
            self.id, r.code
        );
        Ok(Pin { id: r.id, code: r.code, url })
    }

    pub fn pin_token(&self, id: u64, code: &str) -> Result<Option<String>> {
        let r: PinReply = self.get(&format!("{}/api/v2/pins/{id}?code={code}", plex_tv()), None)?;
        Ok(r.token.filter(|t| !t.is_empty()))
    }

    pub fn sign_out(&self, account: &str) -> Result<()> {
        self.agent.delete(format!("{}/api/v2/users/signout", plex_tv()))
            .config().timeout_global(Some(Duration::from_secs(15))).build()
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", account).call().map(drop).map_err(fail)
    }

    pub fn who(&self, account: &str) -> Option<String> {
        let v: Value = self.get(&format!("{}/api/v2/user", plex_tv()), Some(account)).ok()?;
        ["email", "username", "title"].iter().find_map(|k| v[k].as_str().filter(|s| !s.is_empty())).map(Into::into)
    }

    /// Whether the account has a Plex Pass, its own or its Plex Home's. Nothing when Plex didn't answer.
    pub fn has_pass(&self, account: &str) -> Option<bool> {
        let ask = |path: &str| self.get::<Value>(&format!("{}/api/v2/{path}", plex_tv()), Some(account)).ok();
        ask("home/users").and_then(|v| v["subscription"].as_bool()).or_else(|| ask("user").and_then(|v| v["subscription"]["active"].as_bool()))
    }

    pub fn may_download(&self, s: &Server) -> Option<bool> {
        let v: Value = self.get(&format!("{}/", s.url), Some(&s.token)).ok()?;
        let on = &v["MediaContainer"]["allowSync"];
        Some(on == &Value::Bool(true) || on == 1 || on == "1")
    }

    pub(crate) fn servers(&self, account: &str) -> Result<Vec<Resource>> {
        let all: Vec<Resource> = self.get(&format!("{}/api/v2/resources?includeHttps=1&includeRelay=1", plex_tv()), Some(account))?;
        Ok(all.into_iter().filter(|r| r.provides.split(',').any(|p| p == "server")).collect())
    }

    pub(crate) fn reach(&self, r: &Resource) -> Option<Server> {
        let token = r.access_token.clone()?;
        let url = self.quickest(&tiers(&r.connections), &token, &r.client_identifier)?;
        Some(Server { id: r.client_identifier.clone(), name: r.name.clone(), url, token, section: String::new(), others: vec![] })
    }

    /// Tries every address at once. A home one wins, and Plex's relay is the last choice.
    /// One that's further away waits a moment, in case a home one is about to answer.
    fn quickest(&self, all: &[(u8, String)], token: &str, server: &str) -> Option<String> {
        let (tx, rx) = mpsc::channel();
        for (tier, uri) in all.iter().filter(|(_, u)| u.starts_with("https://") || test().is_some_and(|_| u.starts_with("http://127.0.0.1:"))).cloned() {
            let (tx, me, token, server) = (tx.clone(), self.clone(), token.to_owned(), server.to_owned());
            thread::spawn(move || {
                let ok = me.get::<Value>(&format!("{uri}/identity"), None)
                    .is_ok_and(|v| v["MediaContainer"]["machineIdentifier"] == server.as_str())
                    && me.get::<Value>(&format!("{uri}/library/sections"), Some(&token)).is_ok();
                if ok { let _ = tx.send((tier, uri)); }
            });
        }
        drop(tx);
        let mut best = rx.recv().ok()?;
        let end = Instant::now() + Duration::from_millis(1500);
        while best.0 > 0 {
            match rx.recv_timeout(end.saturating_duration_since(Instant::now())) {
                Ok(n) if n.0 < best.0 => best = n,
                Ok(_) => {}
                Err(_) => break,
            }
        }
        Some(best.1)
    }

    /// The best address for a server that's already known, from wherever this computer is now.
    /// Plex doesn't always list every address that works, so ones that worked before are tried too.
    pub fn locate(&self, account: &str, s: &Server) -> Result<Server> {
        let known = once(std::iter::once(s.url.clone()).chain(s.others.clone()));
        let listed = self.servers(account).ok()
            .and_then(|l| l.into_iter().find(|r| r.client_identifier == s.id));
        let token = listed.as_ref().and_then(|r| r.access_token.clone()).unwrap_or_else(|| s.token.clone());
        let mut all = listed.map(|r| tiers(&r.connections)).unwrap_or_default();
        all.extend(known.iter().filter(|u| !all.iter().any(|(_, a)| a == *u)).map(|u| (1, u.clone())).collect::<Vec<_>>());
        let url = self.quickest(&all, &token, &s.id).ok_or("unreachable")?;
        let others = known.into_iter().filter(|u| *u != url).take(6).collect();
        Ok(Server { url, token, others, ..s.clone() })
    }

    /// A key that stops working by itself, made by the server. Only this kind ever goes in an address.
    pub fn temporary_key(&self, s: &Server) -> Result<String> {
        let v: Value = self.get(&format!("{}/security/token?type=delegation&scope=all", s.url), Some(&s.token))?;
        v["MediaContainer"]["token"].as_str().filter(|k| k.starts_with("transient-") && *k != s.token && k.bytes().all(|b| b.is_ascii_alphanumeric() || b"-_".contains(&b)))
            .map(Into::into).ok_or_else(|| "no-key".into())
    }

    /// Whether Sonos can play a song's own file: up to 48 kHz, in stereo.
    pub fn sonos_plays(&self, s: &Server, track: &str) -> Result<bool> {
        let v: Value = self.get(&format!("{}/library/metadata/{track}", s.url), Some(&s.token))?;
        let m = &v["MediaContainer"]["Metadata"][0]["Media"][0];
        let sound = m["Part"][0]["Stream"].as_array().into_iter().flatten().find(|x| x["streamType"] == 2).unwrap_or(&Value::Null);
        Ok(["flac", "mp3", "aac", "alac"].iter().any(|c| m["audioCodec"] == *c)
            && sound["samplingRate"].as_u64().is_some_and(|r| r <= 48_000) && sound["channels"].as_u64().is_none_or(|c| c <= 2))
    }

    pub fn converted(&self, track: &str, at: f64, session: &str) -> String {
        format!("/music/:/transcode/universal/start.mp3?path=%2Flibrary%2Fmetadata%2F{track}&mediaIndex=0&partIndex=0&protocol=http&directPlay=0&directStream=0&musicBitrate=320&maxAudioBitrate=320&offset={}&session={session}&X-Plex-Client-Identifier={}&X-Plex-Product=Monorail&X-Plex-Platform=Chrome&X-Plex-Client-Profile-Extra=add-transcode-target%28type%3DmusicProfile%26context%3Dstreaming%26protocol%3Dhttp%26container%3Dmp3%26audioCodec%3Dmp3%29&", at.floor() as u64, self.id)
    }

    /// A song made smaller, from the second `at` is in. `start` is how long the server may take over the beginning, and `long` over all of it.
    pub fn smaller(&self, s: &Server, track: &str, at: f64, start: Duration, long: Duration) -> Result<impl std::io::Read + Send + use<>> {
        if !track.bytes().all(|b| b.is_ascii_digit()) { return Err("status 400".into()) }
        // Each has its own session, or asking for the next song would end this one.
        let path = self.converted(track, at, &format!("tinytunes-{track}-{}", crate::nanos()));
        let r = self.agent.get(format!("{}{}", s.url, path.trim_end_matches('&'))).config().timeout_global(Some(long)).timeout_recv_response(Some(start)).build()
            .header("X-Plex-Token", &s.token).call().map_err(|e| if matches!(e, ureq::Error::TooManyRedirects) { "status 302".into() } else { fail(e) })?;
        Ok(r.into_body().into_reader())
    }

    pub fn music(&self, url: &str, token: &str) -> Result<Vec<Music>> {
        let v: Value = self.get(&format!("{url}/library/sections"), Some(token))?;
        v["MediaContainer"]["Directory"].as_array().into_iter().flatten().filter(|d| d["type"] == "artist")
            .filter_map(|d| Some((d["key"].as_str()?, d["title"].as_str().unwrap_or("Music"))))
            .map(|(k, title)| {
                let r: Reply<Value> = self.get(&format!("{url}/library/sections/{k}/all?type=9&X-Plex-Container-Start=0&X-Plex-Container-Size=0"), Some(token))?;
                Ok(Music { section: k.into(), title: title.into(), albums: r.container.total })
            }).collect()
    }

    /// `kind` is Plex's number for a type: 8 artist, 9 album, 10 track.
    /// Fetched in pages, since a server can take minutes over a large library in one go.
    /// `watch` hears how many there are so far, out of how many. It stops early once that says no.
    /// The answer also has how many the server says there are.
    pub fn all(&self, s: &Server, kind: u8, sort: &str, watch: impl Fn(usize, usize) -> bool + Sync) -> Result<(Vec<Item>, usize)> {
        let path = format!("/library/sections/{}/all?type={kind}&sort={sort}", s.section);
        let (got, whole) = (AtomicUsize::new(0), AtomicUsize::new(0));
        let wanted = || watch(got.load(Ordering::Relaxed), whole.load(Ordering::Relaxed));
        let page = |start: usize| -> Result<Container<Loose>> {
            if !wanted() { return Err("stopped".into()) }
            let r: Reply<Loose> = self.get(&format!("{}{path}&X-Plex-Container-Start={start}&X-Plex-Container-Size={PAGE}", s.url), Some(&s.token))?;
            whole.store(r.container.total as usize, Ordering::Relaxed);
            got.fetch_add(r.container.metadata.len(), Ordering::Relaxed);
            wanted();
            Ok(r.container)
        };
        let first = page(0)?;
        let total = first.total as usize;
        let mut all = first.metadata;
        let next = AtomicUsize::new(1);
        // Three at a time, to go easy on someone's server.
        let rest: Vec<Result<Vec<_>>> = thread::scope(|sc| {
            let l: Vec<_> = (0..3).map(|_| sc.spawn(|| {
                let mut mine = Vec::new();
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    if i * PAGE >= total { return Ok(mine) }
                    match page(i * PAGE).or_else(|_| page(i * PAGE)) {
                        Ok(p) => mine.push((i, p.metadata)),
                        Err(e) => { next.store(total, Ordering::Relaxed); return Err(e) }
                    }
                }
            })).collect();
            l.into_iter().map(|h| h.join().unwrap()).collect()
        });
        let mut rest: Vec<_> = rest.into_iter().collect::<Result<Vec<_>>>()?.into_iter().flatten().collect();
        rest.sort_by_key(|p| p.0);
        all.extend(rest.into_iter().flat_map(|p| p.1));
        let mut seen = HashSet::new();
        all.retain(|x| x.0.as_ref().is_none_or(|k| seen.insert(k.clone())));
        // Something moved between two pages. All at once can't miss any, but a large library may be too much for one answer.
        if all.len() < total && let Ok(l) = self.items(s, &path) { return Ok((l, total)) }
        Ok((all.into_iter().filter_map(|x| x.1).collect(), total))
    }

    /// Those with the latest of something, such as `updatedAt`, and how many there are in all.
    pub fn latest(&self, s: &Server, kind: u8, by: &str, start: usize, count: usize) -> Result<(Vec<Item>, usize)> {
        let r: Reply<Loose> = self.get(&format!("{}/library/sections/{}/all?type={kind}&sort={by}:desc&X-Plex-Container-Start={start}&X-Plex-Container-Size={count}", s.url, s.section), Some(&s.token))?;
        Ok((r.container.metadata.into_iter().filter_map(|x| x.1).collect(), r.container.total as usize))
    }

    pub fn glimpse(&self, s: &Server, sort: &str, count: usize) -> Result<Vec<Item>> {
        self.items(s, &format!("/library/sections/{}/all?type=9&sort={sort}&X-Plex-Container-Start=0&X-Plex-Container-Size={count}", s.section))
    }

    /// An item Plex sends in a shape we don't expect is left out, so it can't cost the whole library.
    pub fn items(&self, s: &Server, path: &str) -> Result<Vec<Item>> {
        let r: Reply<Loose> = self.get(&format!("{}{path}", s.url), Some(&s.token))?;
        Ok(r.container.metadata.into_iter().filter_map(|x| x.1).collect())
    }

    pub fn playlist_items(&self, s: &Server, id: &str) -> Result<Vec<Item>> { self.items(s, &format!("/playlists/{id}/items")) }

    pub fn make_playlist(&self, s: &Server, title: &str, tracks: &[String]) -> Result<String> {
        let mut r = self.agent.post(format!("{}/playlists?type=audio&smart=0&title={}&uri={}", s.url, escape(title), songs(s, tracks)))
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", &s.token).send_empty().map_err(fail)?;
        let r: Reply<Value> = r.body_mut().read_json().map_err(fail)?;
        r.container.metadata.into_iter().find_map(item).map(|p| p.rating_key).ok_or_else(|| "bad reply".into())
    }
    pub fn add_to_playlist(&self, s: &Server, id: &str, tracks: &[String]) -> Result<()> { self.put(s, &format!("/playlists/{id}/items?uri={}", songs(s, tracks))) }
    pub fn rename_playlist(&self, s: &Server, id: &str, title: &str) -> Result<()> { self.put(s, &format!("/playlists/{id}?title={}", escape(title))) }
    /// Without `after` it goes first.
    pub fn move_in_playlist(&self, s: &Server, id: &str, place: &str, after: Option<&str>) -> Result<()> {
        if place.is_empty() { return Err("bad reply".into()) }
        self.put(s, &format!("/playlists/{id}/items/{place}/move{}", after.map_or(String::new(), |a| format!("?after={a}"))))
    }
    pub fn remove_from_playlist(&self, s: &Server, id: &str, place: &str) -> Result<()> {
        // Without a place, this would be the address of every song in it.
        if place.is_empty() { return Err("bad reply".into()) }
        self.delete(s, &format!("/playlists/{id}/items/{place}"))
    }
    pub fn delete_playlist(&self, s: &Server, id: &str) -> Result<()> { self.delete(s, &format!("/playlists/{id}")) }

    fn put(&self, s: &Server, path: &str) -> Result<()> {
        self.agent.put(format!("{}{path}", s.url))
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", &s.token).send_empty().map(drop).map_err(fail)
    }
    fn delete(&self, s: &Server, path: &str) -> Result<()> {
        self.agent.delete(format!("{}{path}", s.url))
            .header("Accept", "application/json").header("X-Plex-Client-Identifier", &self.id).header("X-Plex-Product", "Monorail")
            .header("X-Plex-Token", &s.token).call().map(drop).map_err(fail)
    }

    pub fn nearest(&self, s: &Server, id: &str) -> Result<Vec<String>> {
        Ok(self.items(s, &format!("/library/metadata/{id}/nearest?limit=100&maxDistance=0.5"))?.into_iter().map(|a| a.rating_key).collect())
    }

    pub fn about(&self, s: &Server, id: &str) -> Result<Value> {
        let r: Reply<Value> = self.get(&format!("{}/library/metadata/{id}", s.url), Some(&s.token))?;
        r.container.metadata.into_iter().next().ok_or_else(|| "status 404".into())
    }

    /// What TheAudioDB has on an artist, or nothing. It's asked by MusicBrainz ID, and told nothing else.
    pub fn audio_db(&self, brainz: &str) -> Result<Value> {
        let base = test().map_or(AUDIO_DB.into(), |b| b + "/audiodb");
        let mut v: Value = self.outside(&format!("{base}/artist-mb.php?i={brainz}"))?.body_mut().with_config().limit(4 << 20).read_json().map_err(fail)?;
        // It says null for an artist it doesn't know.
        Ok(v["artists"].get_mut(0).map(Value::take).unwrap_or_default())
    }

    pub fn audio_db_picture(&self, url: &str) -> Result<Vec<u8>> {
        let test = test().is_some_and(|b| url.starts_with(&(b + "/audiodb/")));
        if !test && !AUDIO_DB_PICTURES.iter().any(|h| url.starts_with(h)) { return Err("bad picture".into()) }
        self.outside(url)?.body_mut().with_config().limit(12 << 20).read_to_vec().map_err(fail)
    }

    fn outside(&self, url: &str) -> Result<ureq::http::Response<ureq::Body>> {
        self.agent.get(url).config().timeout_global(Some(Duration::from_secs(8))).build().call().map_err(fail)
    }

    pub fn picture(&self, s: &Server, thumb: &str, (w, h): (u32, u32), upscale: bool) -> Result<Vec<u8>> {
        let thumb: String = thumb.bytes().map(|b| if b.is_ascii_alphanumeric() { (b as char).to_string() } else { format!("%{b:02X}") }).collect();
        self.agent.get(format!("{}/photo/:/transcode?width={w}&height={h}&minSize=1&upscale={}&url={thumb}", s.url, upscale as u8))
            .header("X-Plex-Token", &s.token).call().map_err(fail)?
            .body_mut().with_config().limit(20 << 20).read_to_vec().map_err(fail)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_item_with_an_odd_id_is_left_out() {
        let kept = |id: &str, parent: &str| item(serde_json::json!({ "ratingKey": id, "parentRatingKey": parent, "title": "x" })).is_some();
        assert!(kept("12", "7") && kept("12", ""));
        for bad in ["", "../../x", "1/2", "1?a=b"] { assert!(!kept(bad, "7"), "{bad}"); }
        assert!(!kept("12", "../7"));
    }

    #[test]
    fn a_play_is_sent_finished_with_its_own_time() {
        let p = Play { server: "s".into(), track: "9".into(), ms: 200_000, at: 1000 };
        assert_eq!(play_query(&p), "key=%2Flibrary%2Fmetadata%2F9&ratingKey=9&offline=1&state=stopped&time=200000&duration=200000&updatedAt=1000");
    }
}
