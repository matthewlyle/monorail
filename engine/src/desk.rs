//! The queue: what has played, what's playing, what's next, and the similar record or the radio that follows.
//! The app sends what someone did and plays what comes back. Asking the server is a call of its own, `look`, so nothing waits for it.
use crate::{Album, Library, Track};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashSet;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Kind { Album, Playlist }

/// What a song was started from.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Source { pub kind: Kind, pub id: String }

#[derive(Clone, Debug, Serialize)]
pub(crate) struct Item {
    pub id: u64,
    pub from: Source,
    pub track: Track,
    /// Its place in the record or playlist.
    pub index: usize,
    /// You added it, so playing something else keeps it.
    pub mine: bool,
    /// It came from a radio, so its album doesn't surround it.
    pub stray: bool,
    /// It follows in a list you're playing, and goes when you play something else.
    #[serde(skip)]
    trail: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub(crate) struct Radio { pub name: String, pub artist: String, pub track: Option<String> }

/// What someone did.
#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
pub(crate) enum Act {
    State,
    /// Whether something similar follows, and what may play when there's no connection.
    Set { similar: bool },
    Here { songs: Option<HashSet<String>>, albums: Option<HashSet<String>> },
    Begin { from: Source, at: usize },
    /// One song, then the ones after it in the list.
    Among { song: String, list: Vec<(String, String)> },
    Add { from: Source, #[serde(default)] song: Option<String>, next: bool },
    Remove { ids: HashSet<u64> },
    Move { ids: HashSet<u64>, to: usize },
    Jump { id: u64 },
    Next,
    Previous,
    /// Plays what's queued when nothing is on.
    Start,
    Artist { artist: String, first: (String, String) },
    /// A downloaded radio, whose first songs are known.
    Kept { artist: String, songs: Vec<(String, String)> },
    Song { album: String, song: String },
    Refresh,
    Toggle,
}

/// A question for the server.
pub(crate) enum Look {
    Similar { album: String, not: HashSet<String>, only: Option<HashSet<String>> },
    Radio { radio: Radio, from: Option<String>, not: HashSet<String>, last: Vec<String>, only: Option<HashSet<String>> },
}

#[derive(Default)]
pub(crate) struct Desk {
    pub played: Vec<Item>,
    pub now: Option<Item>,
    pub queue: Vec<Item>,
    /// A similar record's songs, or the radio's.
    pub after: Vec<Item>,
    pub radio: Option<Radio>,
    similar: bool,
    /// Switched off, the radio stops after what's queued.
    tuned: bool,
    aired: HashSet<String>,
    tuning: bool,
    /// The album `after` was chosen for, and the ones turned down.
    seed: Option<String>,
    passed: HashSet<String>,
    count: u64,
    /// The last song the app was told all about.
    told: u64,
    /// A refresh is on its way.
    turning: bool,
    /// Another set of songs takes the place of the radio's.
    again: bool,
    want: bool,
    turn: u64,
    version: u64,
    songs: Option<HashSet<String>>,
    albums: Option<HashSet<String>>,
}

impl Desk {
    pub fn new() -> Self { Desk { similar: true, tuned: true, ..Default::default() } }

    fn can(&self, t: &Track) -> bool { self.songs.as_ref().is_none_or(|s| s.contains(&t.id)) }

    /// A record's or a playlist's songs, ready to queue.
    fn waiting(&mut self, l: &Library, f: &Source) -> Vec<Item> {
        let tracks = match f.kind {
            Kind::Album => l.tracks.get(&f.id).cloned(),
            Kind::Playlist => l.playlists.iter().find(|p| p.id == f.id).map(|p| p.tracks.clone()),
        };
        tracks.unwrap_or_default().into_iter().enumerate().map(|(index, track)| {
            self.count += 1;
            Item { id: self.count, from: f.clone(), track, index, mine: false, stray: false, trail: false }
        }).collect()
    }

    fn one(&mut self, l: &Library, album: &str, song: &str) -> Option<Item> {
        self.waiting(l, &Source { kind: Kind::Album, id: album.into() }).into_iter().find(|q| q.track.id == song)
    }

    /// The playing song joins the ones already played.
    fn leave(&mut self, next: Option<&Item>) {
        let Some(s) = &self.now else { return };
        if next.is_some_and(|n| n.track.id == s.track.id && n.from == s.from) { return }
        self.played.push(s.clone());
        self.trim();
    }
    fn trim(&mut self) { let extra = self.played.len().saturating_sub(5); self.played.drain(..extra); }

    /// The radio goes off, and its songs with it.
    fn silence(&mut self) {
        if self.radio.take().is_none() { return }
        self.turn += 1;
        self.tuned = true;
        self.tuning = false;
        self.aired.clear();
        self.after.clear();
        self.seed = None;
    }

    fn drop_trail(&mut self) { self.queue.retain(|q| !q.trail) }

    fn last_album(&self) -> Option<String> { self.queue.last().or(self.now.as_ref()).map(|q| q.track.album.clone()) }

    fn taken(&self) -> HashSet<String> {
        self.played.iter().chain(&self.queue).chain(&self.now).map(|q| q.track.album.clone()).chain(self.passed.iter().cloned()).collect()
    }

    /// Finds what follows as soon as the end of the queue changes, long before it's needed.
    fn ahead(&mut self) {
        if self.radio.is_some() {
            if !self.tuned {
                self.turn += 1;
                self.after.clear();
                self.tuning = false;
            } else if self.again || !self.tuning && self.after.len() < 12 {
                self.turn += 1;
                self.tuning = true;
                self.want = true;
            }
            return;
        }
        let s = if self.similar { self.last_album() } else { None };
        let queued = self.after.first().is_some_and(|a| self.queue.iter().chain(&self.now).any(|q| q.track.album == a.track.album));
        if s == self.seed && !queued { return }
        self.turn += 1;
        self.seed = s;
        if self.seed.is_none() { self.after.clear() } else { self.want = true }
    }

    pub fn question(&self) -> Option<(u64, Look)> {
        if let Some(r) = &self.radio {
            let before: Vec<&Item> = self.now.iter().chain(&self.queue).chain(self.after.iter().filter(|_| !self.again)).collect();
            let before = &before[before.len().saturating_sub(4)..];
            return Some((self.turn, Look::Radio { radio: r.clone(), from: before.last().map(|q| q.track.id.clone()), not: self.aired.clone(), last: before.iter().map(|q| q.track.album.clone()).collect(), only: self.songs.clone() }));
        }
        Some((self.turn, Look::Similar { album: self.seed.clone()?, not: self.taken(), only: self.albums.clone() }))
    }

    /// The radio has been through everything, so it starts over.
    pub fn start_over(&mut self) { self.aired = self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).map(|q| q.track.id.clone()).collect() }

    pub fn is(&self, turn: u64) -> bool { self.turn == turn }

    pub fn follow(&mut self, l: &Library, id: Option<String>) -> Value {
        self.after = id.map(|id| self.waiting(l, &Source { kind: Kind::Album, id })).unwrap_or_default();
        self.found(None)
    }

    pub fn air(&mut self, l: &Library, songs: Vec<(String, String)>) -> Value {
        let new = self.aired(l, songs);
        self.tuning = false;
        let ids: HashSet<u64> = new.iter().map(|q| q.id).collect();
        if !new.is_empty() {
            if self.again { self.after = new } else { self.after.extend(new) }
        }
        self.again = false;
        self.found(Some(ids))
    }

    fn found(&mut self, new: Option<HashSet<u64>>) -> Value {
        let arriving: Vec<u64> = self.after.iter().map(|q| q.id).filter(|id| new.as_ref().is_none_or(|n| n.contains(id))).collect();
        let turning = std::mem::take(&mut self.turning);
        let mut v = self.state();
        v["arriving"] = json!(arriving);
        v["turning"] = json!(turning);
        v
    }

    /// Songs a radio chose, ready to queue.
    fn aired(&mut self, l: &Library, songs: Vec<(String, String)>) -> Vec<Item> {
        songs.into_iter().filter_map(|(a, s)| {
            let mut q = self.one(l, &a, &s).filter(|q| self.can(&q.track))?;
            q.stray = true;
            self.aired.insert(s);
            Some(q)
        }).collect()
    }

    fn rewind(&mut self, i: usize) -> Option<Item> {
        if i >= self.played.len() { return None }
        let mut back = self.played.split_off(i);
        let q = back.remove(0);
        back.extend(self.now.take());
        back.append(&mut self.queue);
        self.queue = back;
        Some(q)
    }

    /// What Next plays, or the one at `i` after what's playing. `quick` finds something from what's saved, when skipping outruns the server.
    fn advance(&mut self, l: &Library, i: Option<usize>, quick: &dyn Fn(Look) -> Quick) -> Option<Item> {
        if self.queue.is_empty() && self.goes_on() && (if self.radio.is_some() { self.after.len() <= i.unwrap_or(0) } else { self.after.is_empty() }) {
            if self.radio.is_none() { self.seed = self.last_album() }
            match self.question().map(|q| quick(q.1)) {
                Some(Quick::Songs(s)) => { let mut new = self.aired(l, s); self.after.append(&mut new) }
                Some(Quick::Album(Some(id))) => { self.turn += 1; self.after = self.waiting(l, &Source { kind: Kind::Album, id }) }
                _ => {}
            }
        }
        let at = i.or_else(|| self.queue.iter().chain(&self.after).position(|q| self.can(&q.track))).filter(|i| *i < self.queue.len() + self.after.len());
        self.leave(None);
        let Some(i) = at else { return None };
        if i < self.queue.len() { return self.queue.drain(..=i).next_back() }
        let i = i - self.queue.len();
        self.queue.clear();
        let q = self.after.drain(..=i).next_back();
        if self.radio.is_none() {
            self.queue = std::mem::take(&mut self.after);
            self.seed = None;
        }
        q
    }

    fn goes_on(&self) -> bool { if self.radio.is_some() { self.tuned } else { self.similar } }

    fn tune_in(&mut self, r: Radio, mut songs: Vec<Item>) -> bool {
        if songs.is_empty() { return false }
        self.silence();
        self.drop_trail();
        self.turn += 1;
        let q = songs.remove(0);
        self.aired = songs.iter().map(|q| q.track.id.clone()).chain([q.track.id.clone()]).collect();
        self.queue.retain(|q| q.mine);
        self.after = songs;
        self.radio = Some(r);
        self.turning = false;
        // If it's the song that's playing, it carries on.
        if self.now.as_ref().is_some_and(|n| n.track.id == q.track.id) { return false }
        self.leave(Some(&q));
        self.now = Some(q);
        true
    }

    /// Does it, and says how things are now. `play` says to play the song that's on now, and `same` that it's the one asked for.
    pub fn act(&mut self, l: &Library, a: Act, quick: &dyn Fn(Look) -> Quick) -> Value {
        let (mut play, mut forward, mut same) = (false, true, true);
        self.want = false;
        match a {
            Act::State => {}
            Act::Set { similar } => self.similar = similar,
            Act::Here { songs, albums } => {
                self.songs = songs;
                self.albums = albums;
                if self.now.is_some() && (self.after.is_empty() || self.after.iter().any(|q| !self.can(&q.track))) {
                    // What follows can't be played any more, so something else does.
                    if self.radio.is_some() {
                        let songs = self.songs.clone();
                        self.after.retain(|q| songs.as_ref().is_none_or(|s| s.contains(&q.track.id)));
                        self.tuning = false;
                    } else { self.seed = None }
                }
            }
            Act::Begin { from, at } => {
                self.drop_trail();
                let mut all = self.waiting(l, &from);
                let at = at.min(all.len().saturating_sub(1));
                if let Some(i) = (at..all.len()).find(|i| self.can(&all[*i].track)) {
                    self.silence();
                    let mut rest = all.split_off(i);
                    let q = rest.remove(0);
                    self.leave(Some(&q));
                    rest.extend(self.queue.drain(..).filter(|q| q.mine));
                    self.queue = rest;
                    self.now = Some(q);
                    (play, same) = (true, i == at);
                }
            }
            Act::Among { song, list } => {
                let at = list.iter().position(|x| x.1 == song).unwrap_or(list.len());
                let mut all: Vec<Item> = list[at..].iter().filter_map(|(a, s)| self.one(l, a, s)).collect();
                all.retain(|q| self.can(&q.track));
                if !all.is_empty() {
                    self.drop_trail();
                    self.silence();
                    let q = all.remove(0);
                    self.leave(Some(&q));
                    for q in &mut all { q.mine = true; q.trail = true }
                    all.extend(self.queue.drain(..).filter(|q| q.mine));
                    self.queue = all;
                    self.now = Some(q);
                    play = true;
                }
            }
            Act::Add { from, song, next } => {
                let mut new = self.waiting(l, &from);
                if let Some(s) = song { new.retain(|q| q.track.id == s) }
                for q in &mut new { q.mine = true }
                if next { new.append(&mut self.queue); self.queue = new } else { self.queue.append(&mut new) }
            }
            Act::Remove { ids } => {
                self.played.retain(|q| !ids.contains(&q.id));
                self.queue.retain(|q| !ids.contains(&q.id));
                let all = !self.after.is_empty() && self.after.iter().all(|q| ids.contains(&q.id));
                // With all of its songs gone, the similar record makes way for another.
                if all { self.refresh() } else { self.after.retain(|q| !ids.contains(&q.id)) }
            }
            Act::Move { ids, to } => {
                let (l, mut rest): (Vec<Item>, Vec<Item>) = self.queue.drain(..).partition(|q| ids.contains(&q.id));
                let to = to.min(rest.len());
                rest.splice(to..to, l);
                self.queue = rest;
            }
            Act::Jump { id } => {
                let q = if let Some(i) = self.played.iter().position(|q| q.id == id && self.can(&q.track)) { forward = false; self.rewind(i) }
                    else if let Some(i) = self.queue.iter().chain(&self.after).position(|q| q.id == id && self.can(&q.track)) { self.advance(l, Some(i), quick) } else { None };
                if q.is_some() { self.now = q; play = true }
            }
            Act::Next => {
                self.now = self.advance(l, None, quick);
                play = self.now.is_some();
            }
            Act::Previous => {
                forward = false;
                // The song before on the same record, or else the last one played.
                let before = match &self.now {
                    Some(s) if !s.mine && !s.stray && s.index > 0 && self.played.last().is_none_or(|p| p.from != s.from) => {
                        let (f, i, id) = (s.from.clone(), s.index, s.track.id.clone());
                        let all = self.waiting(l, &f);
                        // Liked Songs changes while it plays, so there a song is found by name.
                        let i = if f.id == crate::likes::ID { all.iter().position(|q| q.track.id == id).unwrap_or(i) } else { i };
                        all.into_iter().rfind(|q| q.index < i && self.can(&q.track))
                    }
                    _ => None,
                };
                let q = if before.is_some() {
                    if let Some(s) = self.now.take() { self.queue.insert(0, s) }
                    before
                } else { self.played.iter().rposition(|q| self.can(&q.track)).and_then(|i| self.rewind(i)) };
                if q.is_some() { self.now = q; play = true }
            }
            Act::Start => if self.now.is_none() {
                let q = if self.queue.iter().chain(&self.after).any(|q| self.can(&q.track)) { self.advance(l, None, quick) }
                    else { self.played.len().checked_sub(1).and_then(|i| self.rewind(i)) };
                self.now = q;
                play = self.now.is_some();
            },
            Act::Artist { artist, first } => {
                let songs = self.aired(l, vec![first]);
                play = self.tune_in(Radio { name: artist.clone(), artist, track: None }, songs);
            }
            Act::Kept { artist, songs } => {
                let songs = self.aired(l, songs);
                play = self.tune_in(Radio { name: artist.clone(), artist, track: None }, songs);
            }
            Act::Song { album, song } => {
                let songs = self.aired(l, vec![(album.clone(), song)]);
                if let (Some(q), Some(a)) = (songs.first(), l.albums.iter().find(|a| a.id == album)) {
                    let r = Radio { name: q.track.title.clone(), artist: a.artist.clone(), track: Some(q.track.id.clone()) };
                    play = self.tune_in(r, songs);
                }
            }
            Act::Refresh => self.refresh(),
            Act::Toggle => {
                if self.radio.is_some() { self.tuned = !self.tuned } else { self.similar = !self.similar }
                self.turning = self.goes_on();
            }
        }
        self.ahead();
        let mut v = self.state();
        v["look"] = json!(self.want);
        if play { v["play"] = json!({ "forward": forward, "same": same }) }
        v
    }

    /// Finds something else that follows.
    fn refresh(&mut self) {
        self.turning = true;
        if self.radio.is_some() { self.again = true; return }
        if let Some(a) = self.after.first() { self.passed.insert(a.track.album.clone()); }
        self.seed = None;
    }

    /// Songs the app hasn't been told about come whole, and the rest as numbers.
    fn state(&mut self) -> Value {
        self.version += 1;
        let ids = |l: &[Item]| l.iter().map(|q| q.id).collect::<Vec<_>>();
        let told = self.told;
        let new: Vec<&Item> = self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).filter(|q| q.id > told).collect();
        let v = json!({ "version": self.version, "played": ids(&self.played), "now": self.now.as_ref().map(|q| q.id), "queue": ids(&self.queue), "after": ids(&self.after), "items": new, "radio": self.radio, "goes_on": self.goes_on() });
        self.told = self.count;
        v
    }
}

/// An answer from what's saved.
pub(crate) enum Quick { Album(Option<String>), Songs(Vec<(String, String)>) }

/// The artists of these albums, in order.
pub(crate) fn artists(l: &Library, albums: &[String]) -> Vec<String> {
    albums.iter().filter_map(|id| l.albums.iter().find(|a: &&Album| a.id == *id)).map(|a| a.artist.clone()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Six albums of four songs by six artists. Song "2-3" is the last on album 2.
    fn library() -> Library {
        let mut l = Library::default();
        for a in 0..6 {
            l.albums.push(Album { id: a.to_string(), title: a.to_string(), artist: format!("by {a}"), year: None, added: 0, played: None, thumb: None, letter: String::new(), genres: vec![], lossless: false });
            l.tracks.insert(a.to_string(), (0..4).map(|n| Track { plays: 0, kbps: None, bytes: None, id: format!("{a}-{n}"), album: a.to_string(), title: format!("{a}-{n}"), artist: None, disc: 1, number: n, ms: 0, part: "/p".into(), played: None }).collect());
        }
        l
    }
    fn album(id: &str) -> Source { Source { kind: Kind::Album, id: id.into() } }
    struct T { d: Desk, l: Library }
    impl T {
        fn new() -> Self { T { d: Desk::new(), l: library() } }
        fn act(&mut self, a: Act) -> Value { self.d.act(&self.l, a, &|q| match q { Look::Similar { .. } => Quick::Album(Some("5".into())), Look::Radio { .. } => Quick::Songs(vec![("4".into(), "4-0".into())]) }) }
        fn begin(&mut self, id: &str, at: usize) -> Value { self.act(Act::Begin { from: album(id), at }) }
        fn show(&self) -> String {
            let s = |l: &[Item]| l.iter().map(|q| q.track.id.clone()).collect::<Vec<_>>().join(" ");
            format!("{} | {} | {} | {}", s(&self.d.played), self.d.now.as_ref().map_or("", |q| &q.track.id), s(&self.d.queue), s(&self.d.after))
        }
        fn id(&self, song: &str) -> u64 { self.d.played.iter().chain(&self.d.now).chain(&self.d.queue).chain(&self.d.after).find(|q| q.track.id == song).unwrap().id }
    }

    #[test]
    fn an_album_plays_on_and_a_similar_one_follows() {
        let mut t = T::new();
        let v = t.begin("0", 2);
        assert_eq!((v["play"]["same"].as_bool(), v["look"].as_bool()), (Some(true), Some(true)));
        let v = t.d.follow(&t.l, Some("3".into()));
        assert_eq!(v["arriving"].as_array().unwrap().len(), 4);
        assert_eq!(t.show(), " | 0-2 | 0-3 | 3-0 3-1 3-2 3-3");
        assert_eq!(t.act(Act::Next)["look"], json!(false));
        // The similar album becomes the queue once it plays, and another is looked for.
        assert_eq!(t.act(Act::Next)["look"], json!(true));
        assert_eq!(t.show(), "0-2 0-3 | 3-0 | 3-1 3-2 3-3 | ");
    }

    #[test]
    fn skipping_before_the_server_answers_still_plays_something() {
        let mut t = T::new();
        t.begin("0", 3);
        t.act(Act::Next);
        assert_eq!(t.show(), "0-3 | 5-0 | 5-1 5-2 5-3 | ");
    }

    #[test]
    fn songs_you_added_outlive_the_album() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Add { from: album("1"), song: Some("1-2".into()), next: true });
        t.act(Act::Add { from: album("2"), song: Some("2-0".into()), next: false });
        assert_eq!(t.show(), " | 0-0 | 1-2 0-1 0-2 0-3 2-0 | ");
        t.begin("3", 2);
        assert_eq!(t.show(), "0-0 | 3-2 | 3-3 1-2 2-0 | ");
    }

    #[test]
    fn going_back_puts_everything_since_up_next() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Next);
        t.act(Act::Next);
        let id = t.id("0-0");
        assert_eq!(t.act(Act::Jump { id })["play"]["forward"], json!(false));
        assert_eq!(t.show(), " | 0-0 | 0-1 0-2 0-3 | ");
    }

    #[test]
    fn previous_is_the_song_before_on_the_album() {
        let mut t = T::new();
        t.begin("0", 0);
        t.begin("1", 2);
        t.act(Act::Previous);
        assert_eq!(t.show(), "0-0 | 1-1 | 1-2 1-3 | ");
        assert!(T::new().act(Act::Previous).get("play").is_none());
    }

    #[test]
    fn previous_in_liked_songs_keeps_its_place_when_they_change() {
        let mut t = T::new();
        let liked = |l: &Library, songs: &[&str]| crate::Playlist { id: crate::likes::ID.into(), title: String::new(), played: None, added: 0, tracks: songs.iter().map(|s| l.tracks[&s[..1]].iter().find(|t| t.id == *s).unwrap().clone()).collect() };
        t.l.playlists = vec![liked(&t.l, &["0-0", "1-0", "2-0", "3-0"])];
        t.act(Act::Begin { from: Source { kind: Kind::Playlist, id: crate::likes::ID.into() }, at: 3 });
        t.l.playlists = vec![liked(&t.l, &["0-0", "2-0", "3-0"])];
        t.act(Act::Previous);
        assert_eq!(t.show(), " | 2-0 | 3-0 | ");
        // The one that's playing isn't liked any more, so it's the one before where it was.
        t.l.playlists = vec![liked(&t.l, &["0-0", "3-0"])];
        t.act(Act::Previous);
        assert_eq!(t.show(), " | 0-0 | 2-0 3-0 | ");
    }

    #[test]
    fn jumping_ahead_skips_what_is_between() {
        let mut t = T::new();
        t.begin("0", 0);
        t.d.follow(&t.l, Some("3".into()));
        let id = t.id("3-1");
        t.act(Act::Jump { id });
        assert_eq!(t.show(), "0-0 | 3-1 | 3-2 3-3 | ");
    }

    #[test]
    fn moving_and_removing() {
        let mut t = T::new();
        t.begin("0", 0);
        let ids = [t.id("0-3")].into();
        t.act(Act::Move { ids, to: 0 });
        assert_eq!(t.show(), " | 0-0 | 0-3 0-1 0-2 | ");
        t.d.follow(&t.l, Some("3".into()));
        let ids = t.d.after.iter().map(|q| q.id).collect();
        // Taking out all of the similar album asks for another, and never the same one.
        assert_eq!(t.act(Act::Remove { ids })["look"], json!(true));
        assert!(matches!(t.d.question(), Some((_, Look::Similar { not, .. })) if not.contains("3")));
    }

    #[test]
    fn switched_off_nothing_follows() {
        let mut t = T::new();
        t.begin("0", 3);
        t.d.follow(&t.l, Some("3".into()));
        let v = t.act(Act::Toggle);
        assert_eq!((v["goes_on"].as_bool(), v["look"].as_bool()), (Some(false), Some(false)));
        assert_eq!(t.show(), " | 0-3 |  | ");
        assert!(t.act(Act::Next)["now"].is_null());
        // Play goes back to the last song.
        t.act(Act::Start);
        assert_eq!(t.show(), " | 0-3 |  | ");
    }

    #[test]
    fn a_radio_keeps_going_until_something_else_plays() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Add { from: album("1"), song: Some("1-2".into()), next: false });
        let v = t.act(Act::Song { album: "2".into(), song: "2-1".into() });
        assert_eq!((v["radio"]["name"].as_str(), v["look"].as_bool()), (Some("2-1"), Some(true)));
        t.d.air(&t.l, vec![("3".into(), "3-0".into()), ("4".into(), "4-1".into())]);
        assert_eq!(t.show(), "0-0 | 2-1 | 1-2 | 3-0 4-1");
        t.act(Act::Next);
        t.act(Act::Next);
        assert_eq!(t.show(), "0-0 2-1 1-2 | 3-0 |  | 4-1");
        t.act(Act::Refresh);
        t.d.air(&t.l, vec![("5".into(), "5-0".into())]);
        assert_eq!(t.show(), "0-0 2-1 1-2 | 3-0 |  | 5-0");
        let v = t.begin("0", 0);
        assert!(v["radio"].is_null());
        assert_eq!(t.show(), "0-0 2-1 1-2 3-0 | 0-0 | 0-1 0-2 0-3 | ");
    }

    #[test]
    fn a_radio_from_the_playing_song_carries_on() {
        let mut t = T::new();
        t.begin("0", 1);
        assert!(t.act(Act::Song { album: "0".into(), song: "0-1".into() }).get("play").is_none());
        assert_eq!(t.show(), " | 0-1 |  | ");
    }

    #[test]
    fn without_a_connection_only_what_is_here_plays() {
        let mut t = T::new();
        t.act(Act::Here { songs: Some(["0-2", "4-0"].map(String::from).into()), albums: Some(["0", "4"].map(String::from).into()) });
        assert_eq!(t.begin("0", 0)["play"]["same"], json!(false));
        assert_eq!(t.show(), " | 0-2 | 0-3 | ");
        t.d.follow(&t.l, Some("4".into()));
        t.act(Act::Next);
        assert_eq!(t.show(), "0-2 | 4-0 | 4-1 4-2 4-3 | ");
    }

    #[test]
    fn a_list_you_were_playing_goes_when_something_else_does() {
        let mut t = T::new();
        t.act(Act::Among { song: "1-0".into(), list: vec![("0".into(), "0-0".into()), ("1".into(), "1-0".into()), ("2".into(), "2-3".into())] });
        assert_eq!(t.show(), " | 1-0 | 2-3 | ");
        t.begin("4", 3);
        assert_eq!(t.show(), "1-0 | 4-3 |  | ");
    }

    #[test]
    fn a_song_is_only_described_once() {
        let mut t = T::new();
        assert_eq!(t.begin("0", 0)["items"].as_array().unwrap().len(), 4);
        assert_eq!(t.act(Act::Next)["items"].as_array().unwrap().len(), 0);
    }
}
