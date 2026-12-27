//! A song the server makes smaller as it sends it, fetched into a file the app plays from while it grows.
//!
//! Neither phone's own player can carry on with one of these after the connection breaks: it has no length, and can't be
//! asked for from a given byte. Here it's asked for again from the second it had reached, and joined on between two frames.
use crate::plex::{Client, Result, Server};
use serde::Serialize;
use std::{collections::HashMap, fs::File, io::{Read, Write}, path::PathBuf, sync::{Arc, Condvar, Mutex, RwLock, atomic::{AtomicU64, Ordering}, mpsc}, thread, time::{Duration, Instant}};

/// How long nothing may arrive before the connection counts as broken. A server takes longer over the start.
const QUIET: Duration = Duration::from_secs(6);
const START: Duration = Duration::from_secs(20);
/// The most to wait between two tries.
const REST: Duration = Duration::from_secs(3);

#[derive(Clone, Default, Serialize)]
pub struct Fed {
    /// What's in the file so far, and what will be once it's all there. 0 until the song has started to arrive.
    pub bytes: u64,
    pub size: u64,
    /// How much of the song that is, from where it was asked for.
    pub seconds: f64,
    pub done: bool,
    /// The server won't make this one smaller. A broken connection never comes to this.
    pub failed: bool,
}

#[derive(Default)]
struct State { fed: Fed, dropped: bool, again: bool }

pub struct Feed {
    pub path: PathBuf,
    state: Mutex<State>,
    turn: Condvar,
}

/// The ones being fetched or played. They go with the engine, such as when you change library.
pub struct Feeds { dir: PathBuf, last: AtomicU64, all: Mutex<HashMap<u64, Arc<Feed>>> }

impl Feeds {
    pub fn new(dir: PathBuf) -> Self {
        // What was left when the app last ended.
        let _ = std::fs::remove_dir_all(&dir);
        Feeds { dir, last: AtomicU64::new(crate::nanos() >> 20 << 10), all: Mutex::default() }
    }

    pub fn start(&self, client: &Client, server: &Arc<RwLock<Option<Server>>>, track: String, at: f64, ms: u64) -> Result<(u64, PathBuf)> {
        std::fs::create_dir_all(&self.dir).map_err(|e| e.to_string())?;
        let id = self.last.fetch_add(1, Ordering::Relaxed);
        let f = Feed::start(client.clone(), server.clone(), track, at, ms, self.dir.join(format!("{id}.mp3")))?;
        let path = f.path.clone();
        self.all.lock().unwrap().insert(id, f);
        Ok((id, path))
    }

    pub fn look(&self, id: u64) -> Option<Fed> { self.all.lock().unwrap().get(&id).map(|f| f.look()) }
    pub fn again(&self) { for f in self.all.lock().unwrap().values() { f.again() } }
    pub fn stop(&self, id: u64) { if let Some(f) = self.all.lock().unwrap().remove(&id) { f.stop() } }
}

impl Drop for Feeds {
    fn drop(&mut self) { for f in self.all.get_mut().unwrap().values() { f.stop() } }
}

enum End { Whole, Broken, Refused }

impl Feed {
    pub fn start(client: Client, server: Arc<RwLock<Option<Server>>>, track: String, at: f64, ms: u64, path: PathBuf) -> Result<Arc<Self>> {
        let file = File::create(&path).map_err(|e| e.to_string())?;
        let me = Arc::new(Feed { path, state: Mutex::default(), turn: Condvar::new() });
        let feed = me.clone();
        thread::spawn(move || feed.run(&client, &server, &track, at.max(0.0).floor(), ms as f64 / 1000.0, file));
        Ok(me)
    }

    pub fn look(&self) -> Fed { self.state.lock().unwrap().fed.clone() }

    /// The network is another one now, so a connection that has gone quiet isn't waited for.
    pub fn again(&self) {
        self.state.lock().unwrap().again = true;
        self.turn.notify_all();
    }

    pub fn stop(&self) {
        self.state.lock().unwrap().dropped = true;
        self.turn.notify_all();
        let _ = std::fs::remove_file(&self.path);
    }

    fn run(&self, client: &Client, server: &RwLock<Option<Server>>, track: &str, at: f64, whole: f64, mut file: File) {
        let (mut rest, mut refused, mut short) = (Duration::from_millis(300), 0, false);
        loop {
            let before = self.look().seconds;
            let now = server.read().unwrap().clone();
            let end = now.map_or(End::Broken, |s| self.fetch(client, s, track, at, whole, &mut file));
            let got = self.look().seconds;
            if got > before { (rest, refused) = (Duration::from_millis(300), 0) }
            match end {
                // Plex can be wrong about how long a song is. Asked again, a server with nothing more to send says so.
                End::Whole if at + got >= whole - 3.0 || short && got <= before => return self.finish(got > 0.0, &mut file),
                End::Whole => short = true,
                End::Refused => {
                    refused += 1;
                    if refused == 3 { return self.finish(false, &mut file) }
                }
                End::Broken => {}
            }
            let mut s = self.state.lock().unwrap();
            if !s.dropped && !s.again { s = self.turn.wait_timeout_while(s, rest, |s| !s.dropped && !s.again).unwrap().0 }
            if s.dropped { return }
            s.again = false;
            rest = (rest * 2).min(REST);
        }
    }

    /// Fills up to the size that was promised. What follows the last frame is never heard.
    fn finish(&self, ok: bool, file: &mut File) {
        let mut s = self.state.lock().unwrap();
        let missing = s.fed.size.saturating_sub(s.fed.bytes);
        if ok && missing > 0 && file.write_all(&vec![0; missing as usize]).is_ok() { s.fed.bytes += missing }
        (s.fed.done, s.fed.failed) = (ok, !ok);
    }

    fn fetch(&self, client: &Client, server: Server, track: &str, at: f64, whole: f64, file: &mut File) -> End {
        let have = at + self.look().seconds;
        // It can only be asked for from a whole second, so the part that's here already is left out.
        let mut skip = have - have.floor();
        let (tx, rx) = mpsc::sync_channel::<Result<Vec<u8>>>(16);
        // Reading can't be given up on while it waits, so it has a thread of its own, which ends when nobody listens.
        let (client, track, long) = (client.clone(), track.to_owned(), Duration::from_secs_f64(whole * 4.0 + 600.0));
        thread::spawn(move || {
            let mut body = match client.smaller(&server, &track, have, START, long) {
                Ok(b) => b,
                Err(e) => { let _ = tx.send(Err(e)); return }
            };
            let mut b = vec![0; 16384];
            loop {
                match body.read(&mut b) {
                    Ok(0) => { let _ = tx.send(Ok(vec![])); return }
                    Ok(n) => if tx.send(Ok(b[..n].to_vec())).is_err() { return },
                    Err(_) => { let _ = tx.send(Err("unreachable".into())); return }
                }
            }
        });
        let (mut frames, mut last, mut limit) = (Frames::default(), Instant::now(), START + Duration::from_secs(5));
        loop {
            let ended = match rx.recv_timeout(Duration::from_millis(250)) {
                Ok(Ok(b)) if b.is_empty() => true,
                Ok(Ok(b)) => { frames.0.extend(b); (last, limit) = (Instant::now(), QUIET); false }
                Ok(Err(e)) => return if e.starts_with("status") || e == "signed-out" { End::Refused } else { End::Broken },
                Err(mpsc::RecvTimeoutError::Disconnected) => return End::Broken,
                Err(_) => {
                    let mut s = self.state.lock().unwrap();
                    let again = std::mem::take(&mut s.again) && last.elapsed() > Duration::from_secs(1);
                    if s.dropped || again || last.elapsed() > limit { return End::Broken }
                    continue;
                }
            };
            let (mut out, mut long, mut rate) = (Vec::new(), 0.0, 0.0);
            while let Some((f, seconds)) = frames.next(ended) {
                rate = f.len() as f64 / seconds;
                if skip > seconds / 2.0 { skip -= seconds; continue }
                out.extend(f);
                long += seconds;
            }
            if !out.is_empty() && file.write_all(&out).is_err() { return End::Refused }
            let mut s = self.state.lock().unwrap();
            if s.dropped { return End::Broken }
            if s.fed.size == 0 && long > 0.0 { s.fed.size = (rate * (whole - at + 0.1).max(1.0)) as u64 }
            s.fed.bytes += out.len() as u64;
            s.fed.seconds += long;
            if ended { return End::Whole }
        }
    }
}

/// Takes an MP3 apart into its frames.
#[derive(Default)]
struct Frames(Vec<u8>);

impl Frames {
    /// The next whole frame and how long it lasts. Until the stream has ended, one only counts once another follows it.
    fn next(&mut self, ended: bool) -> Option<(Vec<u8>, f64)> {
        loop {
            let b = &self.0;
            if b.len() < 10 { return None }
            if b.starts_with(b"ID3") {
                let n = 10 + b[6..10].iter().fold(0, |n, x| n << 7 | (*x as usize & 0x7f));
                if b.len() < n { return None }
                self.0.drain(..n);
                continue;
            }
            let Some((n, seconds)) = header(b) else { self.0.drain(..1); continue };
            if b.len() < n + 4 && !(ended && b.len() >= n) { return None }
            if b.len() >= n + 4 && header(&b[n..]).is_none() && !b[n..].starts_with(b"TAG") { self.0.drain(..1); continue }
            let f: Vec<u8> = self.0.drain(..n).collect();
            // This one only describes the file, wrongly once two are joined.
            if f[4..n.min(48)].windows(4).any(|w| w == b"Info" || w == b"Xing") { continue }
            return Some((f, seconds));
        }
    }
}

fn header(b: &[u8]) -> Option<(usize, f64)> {
    if b.len() < 4 || b[0] != 0xff || b[1] & 0xe6 != 0xe2 { return None }
    // MPEG 1, or 2 and 2.5, which have half the samples at lower rates.
    let one = match b[1] >> 3 & 3 { 3 => true, 0 | 2 => false, _ => return None };
    let kbps = if one { [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0] } else { [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0] }[(b[2] >> 4) as usize];
    let hz = [44100, 48000, 32000, 0][(b[2] >> 2 & 3) as usize] >> match b[1] >> 3 & 3 { 3 => 0, 2 => 1, _ => 2 };
    if kbps == 0 || hz == 0 { return None }
    let samples = if one { 1152 } else { 576 };
    Some((samples / 8 * kbps * 1000 / hz + (b[2] >> 1 & 1) as usize, samples as f64 / hz as f64))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{io::{BufRead, BufReader}, net::{TcpListener, TcpStream}, sync::atomic::AtomicUsize};

    const FRAME: f64 = 1152.0 / 48000.0;

    /// 320 kbps at 48 kHz, with its own number inside.
    fn frame(n: u32) -> Vec<u8> {
        let mut f = vec![0; 960];
        f[..4].copy_from_slice(&[0xff, 0xfb, 0xe4, 0]);
        f[100..104].copy_from_slice(&n.to_be_bytes());
        f
    }

    /// A server whose song is `long` seconds. `act` gets each connection, its number, and the song from the second it was asked for.
    fn serve(long: f64, act: impl Fn(TcpStream, usize, Vec<u8>) + Send + Sync + 'static) -> Arc<RwLock<Option<Server>>> {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", l.local_addr().unwrap());
        let (act, count) = (Arc::new(act), AtomicUsize::new(0));
        thread::spawn(move || for c in l.incoming().flatten() {
            let (n, act) = (count.fetch_add(1, Ordering::Relaxed), act.clone());
            thread::spawn(move || {
                let mut line = String::new();
                let mut r = BufReader::new(c.try_clone().unwrap());
                r.read_line(&mut line).unwrap();
                let mut h = String::new();
                while r.read_line(&mut h).unwrap() > 2 { h.clear() }
                let at: f64 = line.split("offset=").nth(1).unwrap().split('&').next().unwrap().parse().unwrap();
                let song = [b"ID3\x04\0\0\0\0\0\x05hello".to_vec()].into_iter().chain(((at / FRAME).round() as u32..(long / FRAME).round() as u32).map(frame)).flatten().collect();
                act(c, n, song);
            });
        });
        Arc::new(RwLock::new(Some(Server { id: "s".into(), name: "s".into(), url, token: "t".into(), section: "1".into(), others: vec![] })))
    }

    fn send(mut c: TcpStream, b: &[u8], whole: bool) {
        let _ = c.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nTransfer-Encoding: chunked\r\n\r\n");
        for p in b.chunks(5000) { let _ = c.write_all(&[format!("{:x}\r\n", p.len()).as_bytes(), p, b"\r\n"].concat()); }
        if whole { let _ = c.write_all(b"0\r\n\r\n"); }
    }

    fn feed(name: &str, s: Arc<RwLock<Option<Server>>>, at: f64, long: f64) -> Arc<Feed> {
        let p = std::env::temp_dir().join(format!("monorail-feed-{name}-{}", std::process::id()));
        Feed::start(Client::new("test".into()), s, "1".into(), at, (long * 1000.0) as u64, p).unwrap()
    }

    fn settled(f: &Feed) -> Fed {
        let end = Instant::now() + Duration::from_secs(15);
        loop {
            let s = f.look();
            if s.done || s.failed { return s }
            assert!(Instant::now() < end, "still going at {} seconds", s.seconds);
            thread::sleep(Duration::from_millis(20));
        }
    }

    fn numbers(f: &Feed) -> Vec<u32> {
        let mut r = Frames(std::fs::read(&f.path).unwrap());
        std::iter::from_fn(|| r.next(true)).map(|(b, _)| u32::from_be_bytes(b[100..104].try_into().unwrap())).collect()
    }

    /// All of the song, in order. A second doesn't begin with a frame, so each join may be out by one: a fortieth of a second.
    fn follows(l: &[u32], from: u32, to: u32, joins: usize) {
        let odd: Vec<_> = l.windows(2).map(|w| w[1] as i64 - w[0] as i64).filter(|d| *d != 1).collect();
        assert!(odd.len() <= joins && odd.iter().all(|d| (0..=2).contains(d)), "{odd:?}");
        assert!(l[0] == from && l[l.len() - 1].abs_diff(to - 1) <= 1, "{} to {}", l[0], l[l.len() - 1]);
    }

    #[test]
    fn a_broken_song_carries_on_where_it_was() {
        // Three connections break in the middle of a frame, and the fourth goes on to the end.
        let s = serve(60.0, |c, n, b| if n < 3 { send(c, &b[..(b.len() / 3).min(400_123)], false) } else { send(c, &b, true) });
        let f = feed("broken", s, 12.0, 60.0);
        let end = settled(&f);
        assert!(end.done);
        follows(&numbers(&f), 500, 2500, 3);
        assert_eq!((end.bytes, std::fs::metadata(&f.path).unwrap().len()), (end.size, end.size));
        f.stop();
        assert!(!f.path.exists());
    }

    #[test]
    fn a_silent_connection_is_given_up_when_the_network_changes() {
        let s = serve(30.0, |c, n, b| if n == 0 { send(c.try_clone().unwrap(), &b[..200_000], false); thread::sleep(Duration::from_secs(30)); drop(c) } else { send(c, &b, true) });
        let f = feed("silent", s, 0.0, 30.0);
        let begun = Instant::now();
        while f.look().seconds < 4.0 { thread::sleep(Duration::from_millis(20)) }
        thread::sleep(Duration::from_millis(1300));
        f.again();
        assert!(settled(&f).done && begun.elapsed() < QUIET);
        follows(&numbers(&f), 0, 1250, 1);
        f.stop();
    }

    #[test]
    fn a_song_shorter_than_plex_says_still_ends() {
        let f = feed("short", serve(20.0, |c, _, b| send(c, &b, true)), 0.0, 40.0);
        assert!(settled(&f).done);
        follows(&numbers(&f), 0, 833, 1);
        f.stop();
    }

    #[test]
    fn a_server_that_wont_is_told_from_a_broken_connection() {
        let f = feed("refused", serve(20.0, |mut c, _, _| { let _ = c.write_all(b"HTTP/1.1 500 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"); }), 0.0, 20.0);
        assert!(settled(&f).failed);
        f.stop();
    }
}
