//! Which music library is in use. Each has its own folder and its own `Engine`: servers number their albums
//! separately, so two libraries' covers, colours and history must never meet.
use crate::{Engine, Library, Request, SMALL, arrange, home, picture_file, plex::{Client, Resource, Result, Server}, read, save, sonos::Speakers, write};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::HashMap, fs, path::{Path, PathBuf}, sync::{Arc, atomic::{AtomicU64, Ordering}, Mutex, RwLock, mpsc}, thread, time::{Duration, Instant}};

/// How long the list waits for servers that may be switched off.
const PATIENCE: Duration = Duration::from_secs(6);

/// The folder each library is kept in, by server and section. The first one is in the app's folder itself.
#[derive(Default, Serialize, Deserialize)]
struct Folders {
    current: String,
    all: HashMap<String, String>,
}

/// Everything the account can reach, as it was last seen.
#[derive(Clone, Default, Serialize, Deserialize)]
struct Listing {
    who: String,
    servers: Vec<Place>,
    /// Other people's servers that didn't answer and never have. They may have music.
    #[serde(default)]
    silent: Vec<String>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Place {
    id: String,
    name: String,
    owned: bool,
    reached: bool,
    libraries: Vec<Shelf>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Shelf {
    section: String,
    title: String,
    albums: u64,
}

/// One cover in a library's pile.
#[derive(Clone, Serialize, Deserialize)]
struct Card {
    id: String,
    thumb: String,
}

pub struct App {
    dir: PathBuf,
    client: Client,
    speakers: Arc<Speakers>,
    now: RwLock<Arc<Engine>>,
    /// Libraries that are being fetched, or are ready to be opened.
    next: Mutex<HashMap<String, (Arc<Engine>, bool)>>,
    /// Goes up whenever those stop being wanted.
    turn: AtomicU64,
    /// How many times someone has signed out.
    outs: AtomicU64,
    folders: Mutex<Folders>,
    /// Servers that answered since the app was opened, with their credentials. These are never written down here.
    found: Mutex<HashMap<String, Server>>,
}

fn key(server: &str, section: &str) -> String { format!("{server}-{section}") }

/// A library's folder, from its key.
fn folder(key: &str) -> String { format!("libraries/{}", key.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '-').collect::<String>()) }

/// Home's covers from the top, one from each row in turn, and then more of the newest.
fn pile(l: &Library, heard: &HashMap<String, home::Heard>, aired: &HashMap<String, home::Aired>) -> Vec<Card> {
    let h = home::home(l, heard, aired, None);
    let mut first: Vec<(usize, &str)> = h.again.iter().enumerate().map(|(i, a)| (2 * i, a.album.as_str()))
        .chain(h.new.iter().enumerate().filter_map(|(i, n)| Some((2 * i + 1, n.albums.first()?.as_str())))).collect();
    first.sort();
    let thumb = |id: &str| l.albums.iter().find(|a| a.id == id).and_then(|a| a.thumb.clone());
    first.into_iter().filter_map(|(_, id)| Some(Card { id: id.into(), thumb: thumb(id)? })).take(24).collect()
}

impl App {
    pub fn open(dir: &Path, client_id: &str) -> Self {
        let _ = fs::create_dir_all(dir);
        let client = Client::new(client_id.into());
        let speakers = Arc::new(Speakers::new(client_id, dir));
        let folders: Folders = read(&dir.join("folders.json")).unwrap_or_default();
        let now = Engine::new(&dir.join(&folders.current), client.clone(), speakers.clone());
        App { dir: dir.into(), client, speakers, now: RwLock::new(Arc::new(now)), next: Mutex::default(), turn: AtomicU64::new(0), outs: AtomicU64::new(0), folders: Mutex::new(folders), found: Mutex::default() }
    }

    /// A library's engine, and its folder. The first library anyone uses gets the app's own folder.
    fn engine(&self, s: &Server) -> Result<Arc<Engine>> {
        let k = key(&s.id, &s.section);
        let mut f = self.folders.lock().unwrap();
        if f.all.is_empty() {
            f.all.insert(k.clone(), String::new());
            save(&self.dir.join("folders.json"), &*f)?;
        }
        let name = f.all.entry(k).or_insert_with_key(|k| folder(k)).clone();
        let e = if name == f.current { self.now.read().unwrap().clone() } else { Arc::new(Engine::new(&self.dir.join(name), self.client.clone(), self.speakers.clone())) };
        *e.server.write().unwrap() = Some(s.clone());
        Ok(e)
    }

    fn show(&self, k: &str, e: Arc<Engine>) -> Result<()> {
        let mut f = self.folders.lock().unwrap();
        let name = f.all.get(k).cloned().ok_or("no library")?;
        f.current = name;
        save(&self.dir.join("folders.json"), &*f)?;
        let old = std::mem::replace(&mut *self.now.write().unwrap(), e.clone());
        if !Arc::ptr_eq(&old, &e) {
            // Whatever it was still doing stops at its next question.
            *old.server.write().unwrap() = None;
            self.speakers.forget();
        }
        Ok(())
    }

    fn adopt(&self, s: &Server) -> Result<()> { self.show(&key(&s.id, &s.section), self.engine(s)?) }

    fn seen(&self) -> Listing { read(&self.dir.join("listing.json")).unwrap_or_default() }

    /// Asks every server on the account what music it has.
    fn look(&self, account: &str) -> Result<Listing> {
        let outs = self.outs.load(Ordering::Relaxed);
        let (who, all) = thread::scope(|sc| {
            let who = sc.spawn(|| self.client.who(account));
            let all = self.client.servers(account);
            (who.join().unwrap(), all)
        });
        let (all, old) = (all?, self.seen());
        let (tx, rx) = mpsc::channel();
        for (i, r) in all.iter().cloned().enumerate() {
            let (tx, c) = (tx.clone(), self.client.clone());
            thread::spawn(move || { let _ = tx.send((i, ask(&c, &r))); });
        }
        drop(tx);
        let mut answers: Vec<Option<(Server, Vec<Shelf>)>> = all.iter().map(|_| None).collect();
        let end = Instant::now() + PATIENCE;
        while let Ok((i, a)) = rx.recv_timeout(end.saturating_duration_since(Instant::now())) { answers[i] = a }
        // Signing out waits for this, or this finds out about it.
        let _still = self.folders.lock().unwrap();
        if self.outs.load(Ordering::Relaxed) != outs { return Err("stopped".into()) }
        let mut silent = vec![];
        let mut servers: Vec<Place> = all.into_iter().zip(answers).filter_map(|(r, a)| {
            let reached = a.is_some();
            let libraries = match a {
                Some((s, l)) => {
                    let mut found = self.found.lock().unwrap();
                    for x in &l { found.insert(key(&s.id, &x.section), Server { section: x.section.clone(), ..s.clone() }); }
                    l
                }
                None => old.servers.iter().find(|p| p.id == r.client_identifier).map(|p| p.libraries.clone()).unwrap_or_default(),
            };
            if !reached && !r.owned && libraries.is_empty() { silent.push(r.name.clone()) }
            // Someone else's server that never answered may have no music at all, so only your own is worth mentioning.
            (!libraries.is_empty() || !reached && r.owned).then_some(Place { id: r.client_identifier, name: r.name, owned: r.owned, reached, libraries })
        }).collect();
        servers.sort_by_key(|p| (!p.owned, p.name.to_lowercase()));
        let l = Listing { who: who.unwrap_or(old.who), servers, silent };
        save(&self.dir.join("listing.json"), &l)?;
        Ok(l)
    }

    /// Gets another library ready beside the one in use. One that was open before is ready at once.
    fn prepare(&self, account: &str, id: &str, section: &str) -> Result<Server> {
        let (k, mine) = (key(id, section), self.turn.load(Ordering::Relaxed));
        let known = || self.found.lock().unwrap().get(&k).cloned();
        let s = match known() {
            Some(s) => s,
            None => { self.look(account)?; known().ok_or("unreachable")? }
        };
        let e = self.engine(&s)?;
        {
            let mut next = self.next.lock().unwrap();
            if self.turn.load(Ordering::Relaxed) != mine { return Err("stopped".into()) }
            next.insert(k.clone(), (e.clone(), false));
        }
        if e.library.read().unwrap().albums.is_empty() {
            e.sync()?;
            e.fresh.store(true, Ordering::Relaxed);
        }
        self.next.lock().unwrap().get_mut(&k).filter(|n| Arc::ptr_eq(&n.0, &e)).ok_or("stopped")?.1 = true;
        Ok(s)
    }

    fn place(&self, k: &str) -> PathBuf {
        let f = self.folders.lock().unwrap();
        self.dir.join(f.all.get(k).cloned().unwrap_or_else(|| folder(k)))
    }

    /// Two small questions to the server, instead of the whole library.
    fn pile(&self, k: &str, ask: bool) -> Result<Vec<Card>> {
        let dir = self.place(k);
        let file = dir.join("pile.json");
        let s = self.found.lock().unwrap().get(k).cloned().filter(|_| ask);
        let Some(s) = s else { return Ok(read(&file).unwrap_or_default()) };
        let (new, old) = thread::scope(|sc| {
            let old = sc.spawn(|| self.client.glimpse(&s, "lastViewedAt:desc", 9));
            (self.client.glimpse(&s, "addedAt:desc", 60), old.join().unwrap())
        });
        let mut all = new?;
        for a in old? { if !all.iter().any(|b| b.rating_key == a.rating_key) { all.push(a) } }
        let l = Library { albums: arrange(vec![], all, vec![]).0, ..Library::default() };
        let p = pile(&l, &read(&dir.join("heard.json")).unwrap_or_default(), &read(&dir.join("aired.json")).unwrap_or_default());
        self.keep(k, &file, &serde_json::to_vec(&p).map_err(|e| e.to_string())?)?;
        Ok(p)
    }

    /// Saves something about a library, unless you've signed out while it was on its way.
    fn keep(&self, k: &str, p: &Path, bytes: &[u8]) -> Result<()> {
        let _still = self.folders.lock().unwrap();
        if !self.found.lock().unwrap().contains_key(k) { return Err("stopped".into()) }
        fs::create_dir_all(p.parent().unwrap()).map_err(|e| e.to_string())?;
        write(p, bytes)
    }

    /// It's kept where the library will look for it once it's open.
    fn pile_cover(&self, k: &str, thumb: &str) -> Result<PathBuf> {
        if !thumb.starts_with('/') { return Err("bad picture".into()) }
        let p = picture_file(&self.place(k), thumb, &SMALL.to_string());
        if !p.exists() {
            let s = self.found.lock().unwrap().get(k).cloned().ok_or("unreachable")?;
            let b = self.client.picture(&s, thumb, (SMALL, SMALL), true)?;
            self.keep(k, &p, &b)?;
        }
        Ok(p)
    }

    fn progress(&self) -> f64 {
        self.next.lock().unwrap().values().map(|(e, ready)| if *ready { 1.0 } else { e.reached.load(Ordering::Relaxed) as f64 / 1000.0 }).fold(0.0, f64::max)
    }

    fn stop_preparing(&self) {
        let mut next = self.next.lock().unwrap();
        self.turn.fetch_add(1, Ordering::Relaxed);
        let now = self.now.read().unwrap();
        for (_, (e, _)) in next.drain() {
            if !Arc::ptr_eq(&e, &now) { *e.server.write().unwrap() = None }
        }
    }

    /// Signing out leaves nothing behind.
    fn forget(&self) {
        let mut f = self.folders.lock().unwrap();
        self.outs.fetch_add(1, Ordering::Relaxed);
        *self.now.read().unwrap().server.write().unwrap() = None;
        self.stop_preparing();
        self.found.lock().unwrap().clear();
        self.speakers.forget();
        for n in ["library.json", "palettes.json", "heard.json", "aired.json", "plays.json", "likes.json", "folders.json", "listing.json", "pile.json"] { let _ = fs::remove_file(self.dir.join(n)); }
        for n in ["covers", "artists", "libraries"] { let _ = fs::remove_dir_all(self.dir.join(n)); }
        *f = Folders::default();
        *self.now.write().unwrap() = Arc::new(Engine::new(&self.dir, self.client.clone(), self.speakers.clone()));
    }

    fn handle(&self, r: Request) -> Result<Value> {
        let v = |x: serde_json::Result<Value>| x.map_err(|e| e.to_string());
        match r {
            Request::UseServer { server } => { self.adopt(&server)?; Ok(Value::Null) }
            Request::Libraries { account, ask } => v(serde_json::to_value(if ask { self.look(&account)? } else { self.seen() })),
            Request::PrepareLibrary { account, server, section } => v(serde_json::to_value(self.prepare(&account, &server, &section)?)),
            Request::OpenLibrary { server, section } => {
                let k = key(&server, &section);
                let (e, ready) = self.next.lock().unwrap().remove(&k).ok_or("not ready")?;
                if !ready { return Err("not ready".into()) }
                self.show(&k, e)?;
                Ok(Value::Null)
            }
            Request::Pile { server, section, ask } => v(serde_json::to_value(self.pile(&key(&server, &section), ask)?)),
            Request::PileCover { server, section, thumb } => Ok(json!(self.pile_cover(&key(&server, &section), &thumb)?)),
            Request::Progress => Ok(json!(self.progress())),
            Request::StopPreparing => { self.stop_preparing(); Ok(Value::Null) }
            Request::Forget { account } => {
                self.forget();
                // Nobody waits for Plex. Without a connection, the sign-in is only gone from here.
                if let Some(a) = account { let c = self.client.clone(); std::thread::spawn(move || c.sign_out(&a)); }
                Ok(Value::Null)
            }
            r => {
                let e = self.now.read().unwrap().clone();
                e.handle(r)
            }
        }
    }

    pub fn call(&self, request: &str) -> String {
        match serde_json::from_str(request).map_err(|e| e.to_string()).and_then(|r| self.handle(r)) {
            Ok(v) => json!({ "ok": v }),
            Err(e) => json!({ "error": e }),
        }.to_string()
    }
}

/// A server at its best address, and its music libraries. Nothing if it can't be reached.
fn ask(c: &Client, r: &Resource) -> Option<(Server, Vec<Shelf>)> {
    let s = c.reach(r)?;
    let l = c.music(&s.url, &s.token).ok()?;
    Some((s, l.into_iter().filter(|m| m.albums > 0).map(|m| Shelf { section: m.section, title: m.title, albums: m.albums }).collect()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn server(id: &str, section: &str) -> Server {
        Server { id: id.into(), name: id.into(), url: "http://127.0.0.1:1".into(), token: "t".into(), section: section.into(), others: vec![] }
    }

    #[test]
    fn each_library_keeps_its_own_history_and_signing_out_removes_it() {
        let dir = std::env::temp_dir().join(format!("tinytunes-libraries-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let heard = |a: &App| a.now.read().unwrap().heard.read().unwrap().contains_key("7");
        let a = App::open(&dir, "test");
        a.adopt(&server("home", "5")).unwrap();
        a.call(r#"{"op":"heard","album":"7","track":"1"}"#);
        assert!(heard(&a) && dir.join("heard.json").exists());
        a.adopt(&server("cabin", "5")).unwrap();
        assert!(!heard(&a));
        // The one last used is there from the start.
        assert!(!heard(&App::open(&dir, "test")));
        a.adopt(&server("home", "5")).unwrap();
        assert!(heard(&a) && heard(&App::open(&dir, "test")));
        a.adopt(&server("home", "6")).unwrap();
        assert!(!heard(&a));
        a.call(r#"{"op":"forget"}"#);
        a.adopt(&server("home", "5")).unwrap();
        assert!(!heard(&a) && !dir.join("libraries").exists());
        let _ = fs::remove_dir_all(&dir);
    }
}
