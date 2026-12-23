//! Keeps the server's dashboard showing what's playing, as Plex's own players do.
//!
//! A server counts a play by itself once a song on the dashboard is past nine tenths. When a play counts is up to the app,
//! so the time that's reported stays short of that until the app says so.
use crate::plex::{Client, Moment, Server};
use serde::Deserialize;
use std::{collections::VecDeque, sync::{Arc, Condvar, Mutex, mpsc}, thread, time::{Duration, Instant}};

const BEAT: Duration = Duration::from_secs(10);
/// Dragging along a song sends no more than this.
const GAP: Duration = Duration::from_secs(1);
/// Paused for this long, it comes off the dashboard.
const PATIENCE: Duration = Duration::from_secs(600);

/// What the app is playing. `play` is its own number for this time through the song.
#[derive(Clone, Debug, Deserialize)]
pub struct Song {
    pub play: i64,
    pub track: String,
    pub ms: u64,
    pub at: u64,
    pub playing: bool,
    pub device: String,
}

#[derive(Clone)]
struct Now {
    server: Server,
    song: Song,
    when: Instant,
}

impl Now {
    fn at(&self) -> u64 {
        let gone = if self.song.playing { self.when.elapsed().as_millis() as u64 } else { 0 };
        if self.song.ms == 0 { self.song.at + gone } else { (self.song.at + gone).min(self.song.ms) }
    }
}

struct Shown {
    now: Now,
    counted: bool,
}

#[derive(Default)]
struct State {
    want: Option<Now>,
    shown: Option<Shown>,
    counts: VecDeque<(Now, mpsc::Sender<bool>)>,
    /// What was last sent, whether or not it arrived, and when.
    tried: Option<(i64, bool, Instant)>,
    /// It jumped to another place in the song.
    moved: bool,
    /// The server ended this one, and whether it has been paused since.
    ended: Option<(i64, bool)>,
    running: bool,
}

pub struct Live {
    client: Client,
    /// The app numbers its songs from the start each time it opens. This keeps them apart.
    run: u64,
    state: Mutex<State>,
    turn: Condvar,
}

fn capped(at: u64, ms: u64, counted: bool) -> u64 {
    if counted || ms == 0 { at } else { at.min((ms * 9 / 10).saturating_sub(1000)) }
}

impl Live {
    pub fn new(client: Client) -> Self {
        Live { client, run: crate::nanos(), state: Mutex::default(), turn: Condvar::new() }
    }

    /// Says what's playing now, or nothing, without waiting for the server. The answer is whether the server has ended it.
    pub fn set(self: &Arc<Self>, server: Option<Server>, song: Option<Song>) -> bool {
        let mut s = self.state.lock().unwrap();
        let now = server.zip(song).map(|(server, song)| Now { server, song, when: Instant::now() });
        match (&now, s.ended) {
            (Some(n), Some((play, paused))) if n.song.play == play => {
                if !n.song.playing { s.ended = Some((play, true)); return false }
                if !paused { return true }
                s.ended = None;
            }
            _ => s.ended = None,
        }
        if let (Some(a), Some(b)) = (&s.want, &now) { s.moved |= a.song.play == b.song.play && a.at().abs_diff(b.at()) > 2000 }
        s.want = now;
        self.wake(&mut s);
        false
    }

    /// Reports a song far enough along for the server to count it, and says whether that worked.
    pub fn count(self: &Arc<Self>, server: Server, play: i64, track: String, ms: u64) -> bool {
        let (tx, rx) = mpsc::channel();
        {
            let mut s = self.state.lock().unwrap();
            if s.ended.is_some_and(|e| e.0 == play) { return false }
            let known = s.want.iter().chain(s.shown.iter().map(|x| &x.now)).find(|n| n.song.play == play);
            let (at, device) = known.map_or((0, String::new()), |n| (n.at(), n.song.device.clone()));
            let song = Song { play, track, ms, at: at.max(ms * 9 / 10 + 1000).min(ms), playing: true, device };
            s.counts.push_back((Now { server, song, when: Instant::now() }, tx));
            self.wake(&mut s);
        }
        rx.recv().unwrap_or(false)
    }

    /// Waits until the server has been told, before the app closes.
    pub fn finish(&self, limit: Duration) {
        let s = self.state.lock().unwrap();
        drop(self.turn.wait_timeout_while(s, limit, |s| s.running));
    }

    fn wake(self: &Arc<Self>, s: &mut State) {
        if !s.running && (s.want.is_some() || s.shown.is_some() || !s.counts.is_empty()) {
            s.running = true;
            let me = self.clone();
            thread::spawn(move || me.run());
        }
        self.turn.notify_all();
    }

    fn run(&self) {
        let mut s = self.state.lock().unwrap();
        loop {
            let next = s.counts.front().map(|c| c.0.song.play).or(s.want.as_ref().map(|w| w.song.play));
            // One song leaves before another arrives. The other way round, the server would take the new one away.
            if s.shown.as_ref().is_some_and(|x| Some(x.now.song.play) != next) {
                let x = s.shown.take().unwrap();
                s.tried = None;
                drop(s);
                let _ = self.send(&x.now, "stopped", x.counted);
                s = self.state.lock().unwrap();
                continue;
            }
            if let Some((n, tx)) = s.counts.pop_front() {
                drop(s);
                let sent = self.send(&n, "playing", true);
                s = self.state.lock().unwrap();
                s.tried = Some((n.song.play, true, Instant::now()));
                let _ = tx.send(sent.is_ok());
                if let Ok(over) = sent { self.arrived(&mut s, n, true, over) }
                continue;
            }
            let Some(w) = &s.want else {
                s.running = false;
                self.turn.notify_all();
                return;
            };
            if !w.song.playing && w.when.elapsed() > PATIENCE { s.want = None; continue }
            let wait = match s.tried {
                Some((play, playing, at)) if (play, playing) == (w.song.play, w.song.playing) => (if s.moved { GAP } else { BEAT }).saturating_sub(at.elapsed()),
                _ => Duration::ZERO,
            };
            if !wait.is_zero() {
                s = self.turn.wait_timeout(s, wait).unwrap().0;
                continue;
            }
            let n = w.clone();
            let counted = s.shown.as_ref().is_some_and(|x| x.counted);
            s.moved = false;
            s.tried = Some((n.song.play, n.song.playing, Instant::now()));
            drop(s);
            let sent = self.send(&n, if n.song.playing { "playing" } else { "paused" }, counted);
            s = self.state.lock().unwrap();
            if let Ok(over) = sent { self.arrived(&mut s, n, counted, over) }
        }
    }

    fn arrived(&self, s: &mut State, n: Now, counted: bool, over: bool) {
        if !over { s.shown = Some(Shown { now: n, counted }); return }
        (s.shown, s.tried) = (None, None);
        if s.want.as_ref().is_some_and(|w| w.song.play == n.song.play) {
            s.ended = Some((n.song.play, !s.want.take().unwrap().song.playing));
        }
    }

    fn send(&self, n: &Now, state: &str, counted: bool) -> crate::plex::Result<bool> {
        let at = capped(n.at(), n.song.ms, counted);
        let play = format!("{}-{}", self.run, n.song.play);
        self.client.live(&n.server, &Moment { track: &n.song.track, state, at, ms: n.song.ms, device: &n.song.device, play: &play })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{io::{Read, Write}, net::TcpListener};

    /// Answers every report, and says which ones came: the song, the state and the time.
    fn server(reply: &'static str) -> (Server, mpsc::Receiver<(String, String, u64)>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}", l.local_addr().unwrap());
        let (tx, rx) = mpsc::channel();
        thread::spawn(move || for c in l.incoming() {
            let mut c = c.unwrap();
            let mut b = vec![];
            let mut part = [0; 2048];
            while !b.windows(4).any(|w| w == b"\r\n\r\n") { match c.read(&mut part) { Ok(n) if n > 0 => b.extend(&part[..n]), _ => break } }
            let r = String::from_utf8_lossy(&b).into_owned();
            let get = |k: &str| r.split([' ', '?', '&']).find_map(|p| p.strip_prefix(k)?.strip_prefix('=')).unwrap_or("").to_string();
            let _ = write!(c, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{reply}", reply.len());
            let _ = tx.send((get("ratingKey"), get("state"), get("time").parse().unwrap()));
        });
        (Server { id: "s".into(), name: "s".into(), url, token: "t".into(), section: "5".into(), others: vec![] }, rx)
    }

    fn song(play: i64, at: u64, playing: bool) -> Song {
        Song { play, track: play.to_string(), ms: 100_000, at, playing, device: "Mac".into() }
    }

    const SOON: Duration = Duration::from_secs(5);
    const FINE: &str = r#"{"MediaContainer":{}}"#;

    #[test]
    fn a_song_is_shown_then_leaves_before_the_next() {
        let (s, rx) = server(FINE);
        let l = Arc::new(Live::new(Client::new("t".into())));
        let next = || { let (t, state, _) = rx.recv_timeout(SOON).unwrap(); (t, state) };
        l.set(Some(s.clone()), Some(song(1, 0, true)));
        assert_eq!(next(), ("1".into(), "playing".into()));
        l.set(Some(s.clone()), Some(song(1, 500, false)));
        assert_eq!(next(), ("1".into(), "paused".into()));
        l.set(Some(s), Some(song(2, 0, true)));
        assert_eq!([next(), next()], [("1".into(), "stopped".into()), ("2".into(), "playing".into())]);
        l.set(None, None);
        l.finish(SOON);
        assert_eq!(next(), ("2".into(), "stopped".into()));
    }

    #[test]
    fn the_server_only_hears_past_nine_tenths_once_it_counts() {
        let (s, rx) = server(FINE);
        let l = Arc::new(Live::new(Client::new("t".into())));
        let at = || rx.recv_timeout(SOON).unwrap().2;
        l.set(Some(s.clone()), Some(song(1, 97_000, false)));
        assert_eq!(at(), 89_000);
        assert!(l.count(s, 1, "1".into(), 100_000));
        assert!((97_000..98_000).contains(&at()));
        l.set(None, None);
        assert!(at() > 90_000);
    }

    #[test]
    fn a_play_that_cannot_be_sent_is_not_counted() {
        let l = Arc::new(Live::new(Client::new("t".into())));
        let s = Server { id: "s".into(), name: "s".into(), url: "http://127.0.0.1:1".into(), token: "t".into(), section: "5".into(), others: vec![] };
        assert!(!l.count(s, 1, "1".into(), 100_000));
    }

    #[test]
    fn a_song_the_server_ended_stays_away_until_it_is_played_again() {
        let (s, rx) = server(r#"{"MediaContainer":{"terminationCode":2006}}"#);
        let l = Arc::new(Live::new(Client::new("t".into())));
        assert!(!l.set(Some(s.clone()), Some(song(1, 0, true))));
        rx.recv_timeout(SOON).unwrap();
        l.finish(SOON);
        assert!(l.set(Some(s.clone()), Some(song(1, 9000, true))));
        assert!(!l.set(Some(s.clone()), Some(song(1, 9000, false))));
        assert!(rx.try_recv().is_err());
        assert!(!l.set(Some(s), Some(song(1, 9000, true))));
        assert_eq!(rx.recv_timeout(SOON).unwrap().1, "playing");
    }
}
