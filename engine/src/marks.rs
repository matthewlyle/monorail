//! What a library was like when it was last read, so the next time only fetches what's new.
use crate::{Engine, Result, likes, now, plex::{Item, Server}, read, save, search};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{sync::atomic::Ordering, thread};

pub(crate) const FILE: &str = "marks.json";
/// A play or a star that was taken back leaves no trace to find, so everything is read once a day.
const TRUST: u64 = 86400;
const PAGE: usize = 200;
/// With more news than this, reading everything is no slower.
const MOST: usize = 2000;

/// Artists, albums and songs are in that order everywhere here, as Plex's 8, 9 and 10.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct Marks { at: u64, count: [usize; 3], changed: [Option<u64>; 3], played: [Option<u64>; 3], rated: Option<u64> }

impl Marks {
    pub fn new(at: u64, all: [(&[Item], usize); 3]) -> Self {
        let last = |f: fn(&Item) -> Option<u64>| all.map(|(l, _)| l.iter().filter_map(f).max());
        Marks { at, count: all.map(|x| x.1), changed: last(|i| i.updated_at.as_u64()), played: last(|i| i.last_viewed_at), rated: last(|i| i.last_rated_at.as_u64())[2] }
    }
}

impl Engine {
    /// Fetches only new plays and likes, when nothing else in the library has changed. Says no when it all has to be read.
    pub(crate) fn catch_up(&self, turn: u64) -> Result<bool> {
        let file = self.dir.join(FILE);
        let Some(m) = read::<Marks>(&file).filter(|m| m.at <= now() && now() < m.at + TRUST) else { return Ok(false) };
        if self.library.read().unwrap().albums.is_empty() { return Ok(false) }
        let had = self.sent_likes();
        let s = self.server()?;
        let same = |i: usize| -> Result<bool> {
            let (l, count) = self.client.latest(&s, 8 + i as u8, "updatedAt", 0, 1)?;
            // Without a date there's no telling.
            Ok(count == m.count[i] && (count == 0 || m.changed[i].is_some() && l.first().and_then(|x| x.updated_at.as_u64()) == m.changed[i]))
        };
        let all: Vec<Result<bool>> = thread::scope(|sc| [0, 1, 2].map(|i| sc.spawn(move || same(i))).into_iter().map(|h| h.join().unwrap()).collect());
        for x in all { if !settle(x)? { return Ok(false) } }
        let played = |i: &Item| i.last_viewed_at;
        let (albums, songs, rated) = thread::scope(|sc| {
            let a = sc.spawn(|| self.since(&s, 9, "lastViewedAt", m.played[1], played));
            let r = sc.spawn(|| self.since(&s, 10, "lastRatedAt", m.rated, |i| i.last_rated_at.as_u64()));
            (a.join().unwrap(), self.since(&s, 10, "lastViewedAt", m.played[2], played), r.join().unwrap())
        });
        let some = |x: Result<Option<Vec<Item>>>| match x { Ok(l) => Ok(l), Err(e) => settle(Err(e)).map(|_| None) };
        let (Some(albums), Some(songs), Some(rated)) = (some(albums)?, some(songs)?, some(rated)?) else { return Ok(false) };

        let known = self.library.read().unwrap().albums.clone();
        let (playlists, mut collections, _still) = self.settled_lists(&s, &known, turn)?;
        self.wanted(turn)?;
        let mut mine = self.likes.lock().unwrap();
        let mut l = self.library.write().unwrap();
        let mut new = false;
        for x in &albums {
            let Some(a) = l.albums.iter_mut().find(|a| a.id == x.rating_key) else { return Ok(false) };
            new |= a.played != x.last_viewed_at;
            a.played = x.last_viewed_at;
        }
        for x in &songs {
            // A song without a file was left out when everything was read.
            let Some(t) = l.tracks.get_mut(&x.parent_rating_key).and_then(|t| t.iter_mut().find(|t| t.id == x.rating_key)) else { continue };
            new |= (t.played, t.plays) != (x.last_viewed_at, x.view_count);
            (t.played, t.plays) = (x.last_viewed_at, x.view_count);
        }
        for x in &rated {
            let at = x.last_rated_at.as_u64().unwrap_or(0);
            new |= if x.user_rating.as_f64().is_some_and(|r| r >= likes::STARS) { l.liked.insert(x.rating_key.clone(), at) != Some(at) } else { l.liked.remove(&x.rating_key).is_some() };
        }
        // Plex sends some in another order every time. One that was really put in another order waits for everything to be read.
        for c in &mut collections {
            let sorted = |a: &[String]| { let mut a = a.to_vec(); a.sort(); a };
            if let Some(o) = l.collections.iter().find(|o| o.id == c.id).filter(|o| sorted(&o.albums) == sorted(&c.albums)) { c.albums.clone_from(&o.albums) }
        }
        let was: Vec<_> = l.playlists.iter().filter(|p| p.id != likes::ID).collect();
        new |= json!([was, l.collections]) != json!([playlists, collections]);
        drop(was);
        // A like that has been sent is only saved with the library from now on.
        new |= mine.iter().any(|x| had.contains(x));
        if new {
            (l.playlists, l.collections) = (playlists, collections);
            save(&self.dir.join("library.json"), &*l)?;
            mine.retain(|x| !had.contains(x));
            let _ = save(&self.dir.join("likes.json"), &*mine);
            likes::over(&mut l, &mine);
            *self.index.write().unwrap() = Some(search::Index::new(&l));
        }
        let top = |l: &[Item], f: fn(&Item) -> Option<u64>, was| l.iter().filter_map(f).max().max(was);
        let next = Marks { played: [m.played[0], top(&albums, played, m.played[1]), top(&songs, played, m.played[2])], rated: top(&rated, |i| i.last_rated_at.as_u64(), m.rated), ..m.clone() };
        if next != m { save(&file, &next)?; }
        self.reached.store(1000, Ordering::Relaxed);
        Ok(true)
    }

    /// Everything as new as `mark` or newer. Nothing when that can't be known: the newest one is gone, the server sorts another way, or there's too much.
    fn since(&self, s: &Server, kind: u8, by: &str, mark: Option<u64>, f: fn(&Item) -> Option<u64>) -> Result<Option<Vec<Item>>> {
        let mut all: Vec<Item> = Vec::new();
        loop {
            let (l, total) = self.client.latest(s, kind, by, all.len(), PAGE)?;
            if !l.is_sorted_by_key(|i| std::cmp::Reverse(f(i))) || all.is_empty() && l.first().and_then(f) < mark { return Ok(None) }
            let (got, old) = (l.len(), l.last().is_none_or(|i| f(i).is_none() || f(i) < mark));
            all.extend(l);
            if old || got == 0 || all.len() >= total { break }
            if all.len() >= MOST { return Ok(None) }
        }
        all.retain(|i| f(i).is_some() && f(i) >= mark);
        Ok(Some(all))
    }
}

/// A server that refuses a question still gets the plain one. One that can't be reached doesn't need another.
fn settle(x: Result<bool>) -> Result<bool> { match x { Err(e) if !["unreachable", "signed-out", "stopped", "no-server"].contains(&e.as_str()) => Ok(false), x => x } }

#[cfg(test)]
mod tests {
    use crate::App;
    use serde_json::{Value, json};
    use std::{fs, io::{BufRead, BufReader, Write}, path::PathBuf, sync::{atomic::{AtomicBool, AtomicUsize, Ordering}, Arc, Mutex}, thread};

    fn cover() -> Vec<u8> {
        let mut b = std::io::Cursor::new(Vec::new());
        image::RgbImage::from_pixel(64, 64, image::Rgb([200, 40, 40])).write_to(&mut b, image::ImageFormat::Png).unwrap();
        b.into_inner()
    }

    /// A server whose library can change. It writes down which questions were for everything, and the pictures and artists it was asked for.
    #[derive(Clone, Default)]
    struct Plex(Arc<Mutex<(Vec<Value>, Vec<Value>, usize, bool)>>, Arc<Mutex<Vec<String>>>, Arc<AtomicUsize>, Arc<Late>);
    /// Whether stars are refused, and what happens once the songs have been read but not yet the collections.
    #[derive(Default)]
    struct Late { refuses: AtomicBool, then: Mutex<Option<Box<dyn FnOnce() + Send>>> }
    impl Plex {
        fn start(&self) -> String {
            let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
            let (url, me) = (format!("http://{}", l.local_addr().unwrap()), self.clone());
            thread::spawn(move || for c in l.incoming().flatten() { let me = me.clone(); thread::spawn(move || me.serve(c)); });
            url
        }
        fn serve(&self, c: std::net::TcpStream) {
            let mut r = BufReader::new(c);
            let mut first = String::new();
            let _ = r.read_line(&mut first);
            let mut line = String::new();
            while r.read_line(&mut line).is_ok_and(|n| n > 2) { line.clear() }
            let rates = first.contains("/:/rate");
            let status = if rates && self.3.refuses.load(Ordering::SeqCst) { "500 No" } else { "200 OK" };
            let b = if rates { if status == "200 OK" { self.rate(&first) } vec![] } else if first.contains("/photo") { self.1.lock().unwrap().push(first.clone()); if first.contains("bad") { vec![] } else { cover() } } else {
                if first.contains("/library/metadata/") { self.1.lock().unwrap().push(first.clone()) }
                if first.contains("/collections?") || first.contains("/collections ") { let f = self.3.then.lock().unwrap().take(); if let Some(f) = f { f() } }
                self.answer(&first).to_string().into_bytes()
            };
            let _ = write!(r.get_mut(), "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: {}\r\n\r\n", b.len()).and_then(|()| r.get_mut().write_all(&b));
        }
        fn rate(&self, q: &str) {
            let n = |k: &str| q.split(k).nth(1).unwrap().split(['&', ' ']).next().unwrap().parse::<f64>().unwrap();
            let (i, stars) = (n("key=") as usize - 1, n("rating="));
            self.song(i, "userRating", if stars < 0.0 { Value::Null } else { json!(stars) });
            self.song(i, "lastRatedAt", json!(70));
        }
        fn answer(&self, q: &str) -> Value {
            let mut x = self.0.lock().unwrap();
            if q.contains("/children") {
                // Another order each time.
                let (mut l, n) = (x.0.clone(), self.2.fetch_add(1, Ordering::Relaxed));
                let by = n % l.len();
                l.rotate_left(by);
                return json!({ "MediaContainer": { "Metadata": l } });
            }
            if q.contains("/collections") { return json!({ "MediaContainer": { "Metadata": [{ "ratingKey": "90", "title": "Some" }] } }) }
            let mut l = if q.contains("type=9") { x.0.clone() } else if q.contains("type=10") { x.1.clone() } else { vec![] };
            let total = l.len();
            let by = q.split("sort=").nth(1).and_then(|s| s.split(":desc").next().filter(|b| b.len() < 20));
            match by {
                Some(by) if !x.3 => l.sort_by_key(|i| std::cmp::Reverse(i[by].as_u64())),
                Some(_) => {}
                None => if q.contains("type=10") { x.2 += 1 },
            }
            let n = |k: &str| q.split(k).nth(1).and_then(|s| s.split(['&', ' ']).next()?.parse::<usize>().ok());
            let l: Vec<_> = l.into_iter().skip(n("Container-Start=").unwrap_or(0)).take(n("Container-Size=").unwrap_or(9999)).collect();
            json!({ "MediaContainer": { "totalSize": total, "Metadata": l } })
        }
        fn song(&self, i: usize, k: &str, v: Value) { self.0.lock().unwrap().1[i][k] = v }
        fn whole(&self) -> usize { self.0.lock().unwrap().2 }
    }
    fn song(id: u32) -> Value { json!({ "ratingKey": id.to_string(), "title": format!("Song {id}"), "parentRatingKey": "7", "index": id, "updatedAt": 100, "Media": [{ "Part": [{ "key": "/p" }] }] }) }

    fn open(name: &str) -> (Plex, App, PathBuf) {
        let p = Plex::default();
        *p.0.lock().unwrap() = (vec![json!({ "ratingKey": "7", "title": "Album", "parentTitle": "Someone", "parentRatingKey": "1", "updatedAt": 100 })], (1..=300).map(song).collect(), 0, false);
        p.song(0, "lastViewedAt", json!(50));
        p.song(1, "lastRatedAt", json!(60));
        p.song(1, "userRating", json!(10.0));
        let dir = std::env::temp_dir().join(format!("tinytunes-marks-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let a = App::open(&dir, "test");
        ask(&a, json!({ "op": "use_server", "server": { "id": "home", "name": "", "url": p.start(), "token": "t", "section": "5" } }));
        ask(&a, json!({ "op": "sync" }));
        assert_eq!(p.whole(), 1);
        (p, a, dir)
    }
    fn ask(a: &App, r: Value) -> Value {
        let v: Value = serde_json::from_str(&a.call(&r.to_string())).unwrap();
        assert!(v.get("error").is_none(), "{v}");
        v["ok"].clone()
    }
    fn liked(a: &App) -> Vec<String> { let mut l: Vec<_> = ask(a, json!({ "op": "library" }))["liked"].as_object().unwrap().keys().cloned().collect(); l.sort(); l }
    fn saved(dir: &std::path::Path, id: &str) -> Value {
        let l: Value = serde_json::from_slice(&fs::read(dir.join("library.json")).unwrap()).unwrap();
        l["tracks"]["7"].as_array().unwrap().iter().find(|t| t["id"] == id).unwrap().clone()
    }

    #[test]
    fn plays_and_likes_arrive_without_reading_everything() {
        let (p, a, dir) = open("few");
        ask(&a, json!({ "op": "sync" }));
        // More than one page of plays, one of them of a song that's been played before.
        for i in 0..250 { p.song(i, "lastViewedAt", json!(1000 + i)); p.song(i, "viewCount", json!(2)) }
        p.song(1, "userRating", Value::Null);
        p.song(1, "lastRatedAt", json!(70));
        p.song(4, "userRating", json!(10.0));
        p.song(4, "lastRatedAt", json!(70));
        ask(&a, json!({ "op": "sync" }));
        assert_eq!((p.whole(), liked(&a)), (1, vec!["5".to_string()]));
        assert_eq!((saved(&dir, "1")["played"].clone(), saved(&dir, "250")["played"].clone(), saved(&dir, "250")["plays"].clone()), (json!(1000), json!(1249), json!(2)));
        let again = App::open(&dir, "test");
        assert_eq!(liked(&again), ["5"]);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn anything_else_reads_everything() {
        type Change = fn(&Plex);
        let all: [(&str, Change); 5] = [
            ("changed", |p| p.song(9, "updatedAt", json!(101))),
            ("added", |p| p.0.lock().unwrap().1.push(song(301))),
            ("removed", |p| { p.0.lock().unwrap().1.pop(); }),
            ("the last star taken back", |p| { p.song(1, "userRating", Value::Null); p.song(1, "lastRatedAt", Value::Null) }),
            ("sorted its own way", |p| { p.0.lock().unwrap().3 = true; p.song(200, "lastViewedAt", json!(80)) }),
        ];
        for (name, change) in all {
            let (p, a, dir) = open(&name.replace(' ', ""));
            change(&p);
            ask(&a, json!({ "op": "sync" }));
            assert_eq!(p.whole(), 2, "{name}");
            ask(&a, json!({ "op": "sync" }));
            let _ = fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn everything_is_read_once_a_day() {
        let (p, a, dir) = open("daily");
        let mut m: Value = serde_json::from_slice(&fs::read(dir.join(super::FILE)).unwrap()).unwrap();
        m["at"] = json!(crate::now() - super::TRUST);
        fs::write(dir.join(super::FILE), m.to_string()).unwrap();
        ask(&a, json!({ "op": "sync" }));
        assert_eq!(p.whole(), 2);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn covers_come_a_few_at_a_time_and_one_that_cant_be_had_is_left() {
        let (p, a, dir) = open("covers");
        p.0.lock().unwrap().0 = (100..160).map(|i| json!({ "ratingKey": i.to_string(), "title": format!("Album {i}"), "parentTitle": format!("Someone {i}"), "addedAt": i, "updatedAt": 100, "thumb": if i == 100 { "/bad".into() } else { format!("/t/{i}") } })).collect();
        ask(&a, json!({ "op": "sync" }));
        let asked = || std::mem::take(&mut *p.1.lock().unwrap());
        // Home shows the 20 newest.
        assert_eq!(ask(&a, json!({ "op": "prepare_covers", "count": 0 })), json!({ "new": 20, "more": true }));
        let l = asked();
        assert!(l.len() == 20 && l.iter().all(|q| (140..160).any(|i| q.contains(&format!("%2Ft%2F{i}")))));
        // One on screen comes on its own, and isn't fetched again with the rest.
        assert_eq!(ask(&a, json!({ "op": "colours", "albums": ["120"] })).as_object().unwrap().len(), 1);
        assert_eq!(ask(&a, json!({ "op": "prepare_covers", "count": 30 })), json!({ "new": 29, "more": true }));
        assert_eq!(ask(&a, json!({ "op": "prepare_covers", "count": 30 })), json!({ "new": 9, "more": false }));
        assert_eq!(asked().len(), 40);
        assert_eq!(ask(&a, json!({ "op": "prepare_covers", "count": 30 })), json!({ "new": 0, "more": false }));
        assert!(asked().is_empty());
        assert_eq!(ask(&App::open(&dir, "test"), json!({ "op": "palettes" })).as_object().unwrap().len(), 59);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_collection_in_another_order_isnt_news() {
        let (p, a, dir) = open("order");
        p.0.lock().unwrap().0.push(json!({ "ratingKey": "11", "title": "Other", "parentTitle": "Someone", "updatedAt": 100 }));
        ask(&a, json!({ "op": "sync" }));
        let saved = || fs::metadata(dir.join("library.json")).unwrap().modified().unwrap();
        let (was, at) = (ask(&a, json!({ "op": "library" })), saved());
        for _ in 0..3 { ask(&a, json!({ "op": "sync" })); }
        assert_eq!((p.whole(), was["collections"][0]["albums"].as_array().unwrap().len()), (2, 2));
        assert_eq!((ask(&a, json!({ "op": "library" })), saved()), (was, at));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_like_sent_from_here_stays() {
        let (p, a, dir) = open("mine");
        ask(&a, json!({ "op": "like", "track": "9", "on": true }));
        ask(&a, json!({ "op": "like", "track": "2", "on": false }));
        for _ in 0..2 { ask(&a, json!({ "op": "sync" })); }
        assert_eq!((p.whole(), liked(&a)), (1, vec!["9".to_string()]));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_like_that_arrives_during_reading_isnt_undone() {
        for whole in [false, true] {
            let (p, a, dir) = open(if whole { "lateall" } else { "latefew" });
            drop(a);
            // Taken back long ago, while the server couldn't be told.
            fs::write(dir.join("likes.json"), json!([{ "server": "home", "track": "2", "on": false, "at": 1, "sent": false }]).to_string()).unwrap();
            if whole { fs::remove_file(dir.join(super::FILE)).unwrap() }
            let a = Arc::new(App::open(&dir, "test"));
            ask(&a, json!({ "op": "use_server", "server": { "id": "home", "name": "", "url": p.start(), "token": "t", "section": "5" } }));
            p.3.refuses.store(true, Ordering::SeqCst);
            let (late, app) = (p.3.clone(), a.clone());
            *p.3.then.lock().unwrap() = Some(Box::new(move || {
                late.refuses.store(false, Ordering::SeqCst);
                ask(&app, json!({ "op": "send_likes" }));
            }));
            ask(&a, json!({ "op": "sync" }));
            assert!(p.3.then.lock().unwrap().is_none() && p.0.lock().unwrap().1[1]["userRating"].is_null());
            assert!(liked(&a).is_empty(), "whole: {whole}");
            ask(&a, json!({ "op": "sync" }));
            assert_eq!((p.whole(), liked(&a)), (1 + whole as usize, vec![]));
            let _ = fs::remove_dir_all(&dir);
        }
    }
}
