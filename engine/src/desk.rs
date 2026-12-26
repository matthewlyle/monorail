//! The queue: what has played, what's playing, what's next, and the similar songs or the radio that follows.
//! The app sends what someone did and plays what comes back. Asking the server is a call of its own, `look`, so nothing waits for it.
use crate::{Album, Library, Track};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashSet;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Kind { Album, Playlist }

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Source { pub kind: Kind, pub id: String }

#[derive(Clone, Debug, Serialize)]
pub(crate) struct Item {
    pub id: u64,
    pub from: Source,
    pub track: Track,
    pub index: usize,
    /// You added it, so playing something else keeps it.
    pub mine: bool,
    /// It came by itself, from a radio or as something similar, so its album doesn't surround it.
    pub stray: bool,
    /// It follows in a list you're playing, and goes when you play something else.
    #[serde(skip)]
    trail: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct Radio { pub name: String, pub artist: String, pub track: Option<String> }

#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
pub(crate) enum Act {
    /// Whether something similar follows. New songs are numbered from above `above`.
    Set { similar: bool, #[serde(default)] above: u64 },
    Here { songs: Option<HashSet<String>> },
    Begin { from: Vec<Source>, at: usize },
    Among { song: String, list: Vec<(String, String)> },
    Add { picks: Vec<Pick>, next: bool },
    /// Any songs in the list go right after what's playing. Played ones stay where they are too.
    PlayNext { ids: HashSet<u64> },
    Remove { ids: HashSet<u64> },
    Move { ids: HashSet<u64>, to: usize },
    Jump { id: u64 },
    Next,
    Previous,
    Start,
    Artist { artist: String, first: (String, String) },
    Kept { artist: String, songs: Vec<(String, String)> },
    Song { album: String, song: String },
    Refresh,
    Toggle,
    /// A room went to this song by itself. It still has the ones it passed, so going back there can land on them.
    Reached { id: u64 },
    Over,
    /// A room that was left playing, with the numbers it knows its songs by.
    Restore { played: Vec<Line>, now: Line, queue: Vec<Line>, after: Vec<Line>, radio: Option<Radio>, tuned: bool },
    Clear,
    /// Empties everything, and holds on to it for `BringBack`.
    PutAway,
    BringBack,
}

#[derive(Deserialize)]
pub(crate) struct Pick { from: Source, at: Option<usize> }

#[derive(Deserialize)]
pub(crate) struct Line { id: u64, from: Source, album: String, song: String, index: usize, mine: bool, stray: bool }

pub(crate) enum Look {
    /// Songs like the ones in `from`, by anyone but the artist of `song`.
    Similar { song: String, from: Vec<String>, not: HashSet<String>, last: Vec<String>, only: Option<HashSet<String>> },
    Radio { radio: Radio, from: Option<String>, not: HashSet<String>, last: Vec<String>, only: Option<HashSet<String>> },
}

#[derive(Default)]
pub(crate) struct Desk {
    pub played: Vec<Item>,
    pub now: Option<Item>,
    pub queue: Vec<Item>,
    pub after: Vec<Item>,
    pub radio: Option<Radio>,
    similar: bool,
    /// Switched off, the radio stops after what's queued.
    tuned: bool,
    aired: HashSet<String>,
    tuning: bool,
    /// The last song that's yours, which the similar ones follow from.
    seed: Option<String>,
    count: u64,
    /// The last song the app was told all about, and earlier ones that have changed since.
    told: u64,
    changed: HashSet<u64>,
    turning: bool,
    again: bool,
    want: bool,
    turn: u64,
    version: u64,
    songs: Option<HashSet<String>>,
    away: Option<Box<Desk>>,
}

impl Desk {
    pub fn new() -> Self { Desk { similar: true, tuned: true, ..Default::default() } }

    fn can(&self, t: &Track) -> bool { self.songs.as_ref().is_none_or(|s| s.contains(&t.id)) }

    fn waiting(&mut self, l: &Library, f: &Source) -> Vec<Item> {
        let tracks = match f.kind {
            Kind::Album => l.tracks.get(&f.id).cloned(),
            Kind::Playlist => l.playlists.iter().find(|p| p.id == f.id).map(|p| p.tracks.clone()),
        };
        // A playlist can have songs from another library.
        tracks.unwrap_or_default().into_iter().enumerate().filter(|(_, t)| l.tracks.contains_key(&t.album)).map(|(index, track)| {
            self.count += 1;
            Item { id: self.count, from: f.clone(), track, index, mine: false, stray: false, trail: false }
        }).collect()
    }

    fn one(&mut self, l: &Library, album: &str, song: &str) -> Option<Item> {
        self.waiting(l, &Source { kind: Kind::Album, id: album.into() }).into_iter().find(|q| q.track.id == song)
    }

    fn restored(l: &Library, all: Vec<Line>) -> Vec<Item> {
        all.into_iter().filter_map(|x| {
            let track = l.tracks.get(&x.album)?.iter().find(|t| t.id == x.song)?.clone();
            Some(Item { id: x.id, from: x.from, track, index: x.index, mine: x.mine, stray: x.stray, trail: false })
        }).collect()
    }

    fn leave(&mut self, next: Option<&Item>) {
        let Some(s) = &self.now else { return };
        if next.is_some_and(|n| n.track.id == s.track.id && n.from == s.from) { return }
        self.played.push(s.clone());
        self.trim();
    }
    fn trim(&mut self) { let extra = self.played.len().saturating_sub(5); self.played.drain(..extra); }

    fn silence(&mut self) {
        if self.radio.take().is_none() { return }
        self.turn += 1;
        self.tuned = true;
        (self.tuning, self.again, self.want) = (false, false, false);
        self.aired.clear();
        self.after.clear();
        self.seed = None;
    }

    fn drop_trail(&mut self) { self.queue.retain(|q| !q.trail) }

    /// Similar songs that played or are waiting aren't yours, unless you moved them up yourself.
    fn own(&self) -> impl DoubleEndedIterator<Item = &Item> { self.now.iter().chain(&self.queue).filter(|q| !q.stray || q.mine) }

    /// Similar songs start over when your last song is another one. While they play it stays the same, so they carry on.
    fn seeded(&mut self) {
        let here: HashSet<&str> = self.now.iter().chain(&self.queue).map(|q| q.track.id.as_str()).collect();
        self.after.retain(|q| !here.contains(q.track.id.as_str()));
        let s = self.own().next_back().map(|q| q.track.id.clone()).or_else(|| self.seed.clone()).or_else(|| self.now.as_ref().map(|q| q.track.id.clone()));
        if s == self.seed { return }
        self.seed = s;
        self.aired.clear();
        (self.again, self.tuning) = (true, false);
    }

    fn ahead(&mut self) {
        let any = self.radio.is_some() || self.now.is_some() || !self.queue.is_empty();
        if !any || !self.goes_on() {
            self.turn += 1;
            self.after.clear();
            self.seed = None;
            (self.tuning, self.want, self.again) = (false, false, false);
            return;
        }
        if self.radio.is_none() { self.seeded() }
        if !self.tuning && (self.again || self.after.len() < 12) {
            self.turn += 1;
            self.tuning = true;
            self.want = true;
        }
    }

    pub fn wanted(&self) -> Option<(u64, Look)> { if self.want { self.question() } else { None } }

    fn question(&self) -> Option<(u64, Look)> {
        let ids = |l: &[&Item]| -> Vec<String> { l.iter().map(|q| q.track.id.clone()).collect() };
        let after = || self.after.iter().filter(|_| !self.again);
        let before: Vec<&Item> = self.now.iter().chain(&self.queue).chain(after()).collect();
        let last = before[before.len().saturating_sub(4)..].iter().map(|q| q.track.album.clone()).collect();
        if let Some(r) = &self.radio {
            return Some((self.turn, Look::Radio { radio: r.clone(), from: before.last().map(|q| q.track.id.clone()), not: self.aired.clone(), last, only: self.songs.clone() }));
        }
        let song = self.seed.clone()?;
        let own: Vec<&Item> = self.own().collect();
        let mut from = ids(&own[own.len().saturating_sub(3)..]);
        if from.is_empty() { from.push(song.clone()) }
        from.extend(after().next_back().or(self.now.as_ref().filter(|q| q.stray)).map(|q| q.track.id.clone()));
        let not = self.aired.iter().cloned().chain(self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).map(|q| q.track.id.clone())).collect();
        Some((self.turn, Look::Similar { song, from, not, last, only: self.songs.clone() }))
    }

    pub fn start_over(&mut self) { self.aired = self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).map(|q| q.track.id.clone()).collect() }

    pub fn is(&self, turn: u64) -> bool { self.turn == turn }

    pub fn air(&mut self, l: &Library, songs: Vec<(String, String)>) -> Value {
        let new = self.aired(l, songs);
        self.tuning = false;
        let ids: HashSet<u64> = new.iter().map(|q| q.id).collect();
        if !new.is_empty() {
            if self.again { self.after = new } else { self.after.extend(new) }
        }
        self.again = false;
        self.found(ids)
    }

    fn found(&mut self, new: HashSet<u64>) -> Value {
        let arriving: Vec<u64> = self.after.iter().map(|q| q.id).filter(|id| new.contains(id)).collect();
        let turning = std::mem::take(&mut self.turning);
        self.want = false;
        self.turn += 1;
        // The app may hear about something done after this first, so these songs are described again then.
        let told = self.told;
        let mut v = self.state();
        self.told = told;
        v["arriving"] = json!(arriving);
        v["turning"] = json!(turning);
        v
    }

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
    fn advance(&mut self, l: &Library, i: Option<usize>, quick: &dyn Fn(Look) -> Vec<(String, String)>) -> Option<Item> {
        if self.queue.is_empty() && self.goes_on() && self.after.len() <= i.unwrap_or(0) && let Some((_, q)) = self.question() {
            let mut new = self.aired(l, quick(q));
            self.after.append(&mut new);
        }
        let at = i.or_else(|| self.queue.iter().chain(&self.after).position(|q| self.can(&q.track))).filter(|i| *i < self.queue.len() + self.after.len());
        self.leave(None);
        let Some(i) = at else { return None };
        if i < self.queue.len() { return self.queue.drain(..=i).next_back() }
        let i = i - self.queue.len();
        self.queue.clear();
        self.after.drain(..=i).next_back()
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
        if self.now.as_ref().is_some_and(|n| n.track.id == q.track.id) { return false }
        self.leave(Some(&q));
        self.now = Some(q);
        true
    }

    /// Does it, and says how things are now. `play` says to play the song that's on now, and `same` that it's the one asked for.
    pub fn act(&mut self, l: &Library, a: Act, quick: &dyn Fn(Look) -> Vec<(String, String)>) -> Value {
        let (mut play, mut forward, mut same) = (false, true, true);
        let before = self.turn;
        match a {
            Act::Set { similar, above } => {
                self.similar = similar;
                self.count = self.count.max(above);
            }
            Act::Here { songs } => {
                self.songs = songs;
                let songs = self.songs.clone();
                self.after.retain(|q| songs.as_ref().is_none_or(|s| s.contains(&q.track.id)));
                self.tuning = false;
            }
            Act::Begin { from, at } => {
                self.drop_trail();
                let mut all: Vec<Item> = from.iter().flat_map(|f| self.waiting(l, f)).collect();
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
            Act::Add { picks, next } => {
                let mut new: Vec<Item> = picks.iter().flat_map(|p| self.waiting(l, &p.from).into_iter().filter(|q| p.at.is_none_or(|i| q.index == i))).collect();
                for q in &mut new { q.mine = true }
                if next { new.append(&mut self.queue); self.queue = new } else { self.queue.append(&mut new) }
            }
            Act::PlayNext { mut ids } => {
                if let Some(s) = &self.now { ids.remove(&s.id); }
                let mut l: Vec<Item> = self.played.iter().filter(|q| ids.contains(&q.id)).cloned().collect();
                for q in &mut l { self.count += 1; q.id = self.count }
                for from in [&mut self.queue, &mut self.after] { l.extend(from.extract_if(.., |q| ids.contains(&q.id))) }
                for q in &mut l { (q.mine, q.trail) = (true, false); self.changed.insert(q.id); }
                self.queue.splice(..0, l);
            }
            Act::Remove { ids } => {
                self.played.retain(|q| !ids.contains(&q.id));
                self.queue.retain(|q| !ids.contains(&q.id));
                let all = !self.after.is_empty() && self.after.iter().all(|q| ids.contains(&q.id));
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
            Act::Reached { id } => {
                let q = if let Some(i) = self.played.iter().rposition(|q| q.id == id) { forward = false; self.rewind(i) }
                    else if let Some(i) = self.queue.iter().chain(&self.after).position(|q| q.id == id) {
                        let passed: Vec<Item> = self.queue.iter().chain(&self.after).take(i).cloned().collect();
                        let q = self.advance(l, Some(i), quick);
                        self.played.extend(passed);
                        self.trim();
                        q
                    } else { None };
                if q.is_some() { self.now = q; play = true }
            }
            Act::Over => {
                self.played.extend(self.now.take());
                self.played.append(&mut self.queue);
                self.played.append(&mut self.after);
                self.trim();
                self.silence();
            }
            Act::Restore { played, now, queue, after, radio, tuned } => if let Some(q) = Self::restored(l, vec![now]).pop() {
                self.silence();
                self.played = Self::restored(l, played);
                self.now = Some(q);
                self.queue.splice(..0, Self::restored(l, queue));
                self.after = Self::restored(l, after);
                (self.radio, self.tuned) = (radio, tuned);
                (self.tuning, self.again) = (false, false);
                if self.radio.is_some() { self.start_over() } else if !self.after.is_empty() {
                    let last = self.own().next_back().or(self.now.as_ref()).map(|q| q.track.id.clone());
                    self.seed = last;
                }
            },
            Act::Clear => { self.empty(); }
            Act::PutAway => if self.now.is_some() || !self.queue.is_empty() {
                let was = self.empty();
                self.away = Some(Box::new(was));
            },
            Act::BringBack => if let Some(was) = self.away.take() {
                let new = self.empty();
                *self = Desk { similar: new.similar, songs: new.songs, count: new.count, told: new.told, version: new.version, turn: self.turn, ..*was };
                // An answer that was on its way when it was put away is ignored, so it's asked for again.
                (self.tuning, self.want, self.again, self.turning) = (false, false, false, false);
                self.changed = self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).map(|q| q.id).collect();
            },
            Act::Refresh => self.refresh(),
            Act::Toggle => {
                if self.radio.is_some() { self.tuned = !self.tuned } else { self.similar = !self.similar }
                self.turning = self.goes_on();
            }
        }
        self.ahead();
        let mut v = self.state();
        v["look"] = json!(self.want && self.turn != before);
        if play { v["play"] = json!({ "forward": forward, "same": same }) }
        v
    }

    /// Leaves only what outlasts a queue, and returns what was there.
    fn empty(&mut self) -> Desk {
        let new = Desk {
            similar: self.similar, songs: self.songs.clone(),
            count: self.count, told: self.told, version: self.version, turn: self.turn + 1, tuned: true, ..Default::default()
        };
        std::mem::replace(self, new)
    }

    fn refresh(&mut self) { (self.turning, self.again, self.tuning) = (true, true, false) }

    /// Songs the app hasn't been told about come whole, and the rest as numbers.
    fn state(&mut self) -> Value {
        self.version += 1;
        let ids = |l: &[Item]| l.iter().map(|q| q.id).collect::<Vec<_>>();
        let told = self.told;
        let new: Vec<&Item> = self.played.iter().chain(&self.now).chain(&self.queue).chain(&self.after).filter(|q| q.id > told || self.changed.contains(&q.id)).collect();
        let v = json!({ "version": self.version, "played": ids(&self.played), "now": self.now.as_ref().map(|q| q.id), "queue": ids(&self.queue), "after": ids(&self.after), "items": new, "radio": self.radio, "goes_on": self.goes_on() });
        self.told = self.count;
        self.changed.clear();
        v
    }
}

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
            l.albums.push(Album { id: a.to_string(), title: a.to_string(), artist: format!("by {a}"), year: None, added: 0, played: None, thumb: None, letter: String::new(), genres: vec![], lossless: false, released: None });
            l.tracks.insert(a.to_string(), (0..4).map(|n| Track { fans: 0, plays: 0, kbps: None, bytes: None, id: format!("{a}-{n}"), album: a.to_string(), title: format!("{a}-{n}"), artist: None, disc: 1, number: n, ms: 0, part: "/p".into(), played: None }).collect());
        }
        l
    }
    fn album(id: &str) -> Source { Source { kind: Kind::Album, id: id.into() } }
    struct T { d: Desk, l: Library }
    impl T {
        fn new() -> Self { T { d: Desk::new(), l: library() } }
        fn act(&mut self, a: Act) -> Value { self.d.act(&self.l, a, &|q| match q { Look::Similar { .. } => vec![("5".into(), "5-0".into())], Look::Radio { .. } => vec![("4".into(), "4-0".into())] }) }
        fn found(&mut self, songs: &[&str]) -> Value { self.d.air(&self.l, songs.iter().map(|s| (s[..1].to_string(), s.to_string())).collect()) }
        fn begin(&mut self, id: &str, at: usize) -> Value { self.act(Act::Begin { from: vec![album(id)], at }) }
        fn show(&self) -> String {
            let s = |l: &[Item]| l.iter().map(|q| q.track.id.clone()).collect::<Vec<_>>().join(" ");
            format!("{} | {} | {} | {}", s(&self.d.played), self.d.now.as_ref().map_or("", |q| &q.track.id), s(&self.d.queue), s(&self.d.after))
        }
        fn id(&self, song: &str) -> u64 { self.d.played.iter().chain(&self.d.now).chain(&self.d.queue).chain(&self.d.after).find(|q| q.track.id == song).unwrap().id }
    }

    #[test]
    fn an_album_plays_on_and_similar_songs_follow() {
        let mut t = T::new();
        let v = t.begin("0", 2);
        assert_eq!((v["play"]["same"].as_bool(), v["look"].as_bool()), (Some(true), Some(true)));
        assert!(matches!(t.d.question(), Some((_, Look::Similar { song, from, .. })) if song == "0-3" && from == ["0-2", "0-3"]));
        assert_eq!(t.found(&["3-0", "4-1", "2-2"])["arriving"].as_array().unwrap().len(), 3);
        assert_eq!(t.show(), " | 0-2 | 0-3 | 3-0 4-1 2-2");
        t.act(Act::Next);
        t.act(Act::Next);
        assert_eq!(t.show(), "0-2 0-3 | 3-0 |  | 4-1 2-2");
    }

    #[test]
    fn similar_songs_top_up_as_they_play_and_stay_near_yours() {
        let mut t = T::new();
        t.begin("0", 3);
        t.found(&["1-0", "2-0", "3-0", "4-0", "1-1", "2-1", "3-1", "4-1", "1-2", "2-2", "3-2", "4-2", "1-3"]);
        assert_eq!(t.act(Act::Next)["look"], json!(false));
        assert_eq!(t.act(Act::Next)["look"], json!(true));
        assert!(matches!(t.d.question(), Some((_, Look::Similar { song, from, not, .. })) if song == "0-3" && from == ["0-3", "1-3"] && not.contains("4-2")));
        t.found(&["5-0"]);
        assert_eq!(t.d.after.len(), 12);
        assert_eq!(t.d.after.last().unwrap().track.id, "5-0");
    }

    #[test]
    fn adding_a_song_looks_again_from_that() {
        let mut t = T::new();
        t.begin("0", 3);
        t.found(&["3-0", "4-0"]);
        t.act(Act::Next);
        let v = t.act(Act::Add { picks: vec![Pick { from: album("1"), at: Some(2) }], next: false });
        assert_eq!(v["look"], json!(true));
        t.found(&["2-0", "5-0"]);
        assert_eq!(t.show(), "0-3 | 3-0 | 1-2 | 2-0 5-0");
    }

    #[test]
    fn refresh_brings_others() {
        let mut t = T::new();
        t.begin("0", 3);
        t.found(&["3-0", "4-0"]);
        assert_eq!(t.act(Act::Refresh)["look"], json!(true));
        assert!(matches!(t.d.question(), Some((_, Look::Similar { not, .. })) if not.contains("3-0") && not.contains("4-0")));
        t.found(&["2-0"]);
        assert_eq!(t.show(), " | 0-3 |  | 2-0");
    }

    #[test]
    fn skipping_before_the_server_answers_still_plays_something() {
        let mut t = T::new();
        t.begin("0", 3);
        t.act(Act::Next);
        assert_eq!(t.show(), "0-3 | 5-0 |  | ");
    }

    #[test]
    fn songs_you_added_outlive_the_album() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Add { picks: vec![Pick { from: album("1"), at: Some(2) }], next: true });
        t.act(Act::Add { picks: vec![Pick { from: album("2"), at: Some(0) }], next: false });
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
        let liked = |l: &Library, songs: &[&str]| crate::Playlist { id: crate::likes::ID.into(), title: String::new(), played: None, added: 0, smart: false, touched: None, tracks: songs.iter().map(|s| l.tracks[&s[..1]].iter().find(|t| t.id == *s).unwrap().clone()).collect() };
        t.l.playlists = vec![liked(&t.l, &["0-0", "1-0", "2-0", "3-0"])];
        t.act(Act::Begin { from: vec![Source { kind: Kind::Playlist, id: crate::likes::ID.into() }], at: 3 });
        t.l.playlists = vec![liked(&t.l, &["0-0", "2-0", "3-0"])];
        t.act(Act::Previous);
        assert_eq!(t.show(), " | 2-0 | 3-0 | ");
        t.l.playlists = vec![liked(&t.l, &["0-0", "3-0"])];
        t.act(Act::Previous);
        assert_eq!(t.show(), " | 0-0 | 2-0 3-0 | ");
    }

    #[test]
    fn jumping_ahead_skips_what_is_between() {
        let mut t = T::new();
        t.begin("0", 0);
        t.found(&["3-0", "4-0", "2-0"]);
        let id = t.id("4-0");
        t.act(Act::Jump { id });
        assert_eq!(t.show(), "0-0 | 4-0 |  | 2-0");
    }

    #[test]
    fn what_was_put_away_comes_back_as_it_was() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Next);
        t.found(&["3-0", "3-1", "3-2", "3-3"]);
        let was = t.show();
        let v = t.act(Act::PutAway);
        assert_eq!((t.show().as_str(), v["now"].is_null(), v.get("play").is_none()), (" |  |  | ", true, true));
        let v = t.act(Act::BringBack);
        assert_eq!((t.show(), v["items"].as_array().unwrap().len()), (was.clone(), 8));
        t.act(Act::BringBack);
        assert_eq!(t.show(), was);
        t.act(Act::PutAway);
        t.act(Act::Clear);
        t.act(Act::BringBack);
        assert_eq!(t.show(), " |  |  | ");
    }

    #[test]
    fn bringing_back_asks_again_for_what_never_came() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::PutAway);
        assert_eq!(t.act(Act::BringBack)["look"], json!(true));
    }

    #[test]
    fn moving_and_removing() {
        let mut t = T::new();
        t.begin("0", 0);
        let ids = [t.id("0-3")].into();
        t.act(Act::Move { ids, to: 0 });
        assert_eq!(t.show(), " | 0-0 | 0-3 0-1 0-2 | ");
        t.found(&["3-0", "3-1", "3-2", "3-3"]);
        let ids = t.d.after.iter().map(|q| q.id).collect();
        assert_eq!(t.act(Act::Remove { ids })["look"], json!(true));
        assert!(matches!(t.d.question(), Some((_, Look::Similar { not, .. })) if not.contains("3-0")));
    }

    #[test]
    fn switched_off_nothing_follows() {
        let mut t = T::new();
        t.begin("0", 3);
        t.found(&["3-0", "3-1", "3-2", "3-3"]);
        let v = t.act(Act::Toggle);
        assert_eq!((v["goes_on"].as_bool(), v["look"].as_bool()), (Some(false), Some(false)));
        assert_eq!(t.show(), " | 0-3 |  | ");
        assert!(t.act(Act::Next)["now"].is_null());
        t.act(Act::Start);
        assert_eq!(t.show(), " | 0-3 |  | ");
    }

    #[test]
    fn a_radio_keeps_going_until_something_else_plays() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Add { picks: vec![Pick { from: album("1"), at: Some(2) }], next: false });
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
        t.act(Act::Here { songs: Some(["0-2", "4-0"].map(String::from).into()) });
        assert_eq!(t.begin("0", 0)["play"]["same"], json!(false));
        assert_eq!(t.show(), " | 0-2 | 0-3 | ");
        t.found(&["4-0", "4-1"]);
        t.act(Act::Next);
        assert_eq!(t.show(), "0-2 | 4-0 |  | ");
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
    fn several_albums_play_as_one() {
        let mut t = T::new();
        t.act(Act::Begin { from: vec![album("0"), album("1")], at: 2 });
        assert_eq!(t.show(), " | 0-2 | 0-3 1-0 1-1 1-2 1-3 | ");
        t.begin("2", 3);
        assert_eq!(t.show(), "0-2 | 2-3 |  | ");
    }

    #[test]
    fn play_next_takes_songs_from_anywhere_in_the_list() {
        let mut t = T::new();
        t.begin("0", 0);
        t.act(Act::Next);
        t.found(&["3-0", "3-1", "3-2", "3-3"]);
        let ids = ["0-0", "0-1", "0-3", "3-2"].map(|s| t.id(s)).into();
        let v = t.act(Act::PlayNext { ids });
        assert_eq!(t.show(), "0-0 | 0-1 | 0-0 0-3 3-2 0-2 | 3-0 3-1 3-3");
        assert!(v["items"].as_array().unwrap().iter().filter(|q| q["mine"] == json!(true)).count() == 3);
        t.begin("2", 3);
        assert_eq!(t.show(), "0-0 0-1 | 2-3 | 0-0 0-3 3-2 | 3-0 3-1 3-3");
    }

    #[test]
    fn a_room_moves_by_itself() {
        let mut t = T::new();
        t.begin("0", 0);
        let id = t.id("0-2");
        assert_eq!(t.act(Act::Reached { id })["play"]["forward"], json!(true));
        assert_eq!(t.show(), "0-0 0-1 | 0-2 | 0-3 | ");
        let id = t.id("0-1");
        t.act(Act::Reached { id });
        assert_eq!(t.show(), "0-0 | 0-1 | 0-2 0-3 | ");
        assert!(t.act(Act::Reached { id: 999 }).get("play").is_none());
        t.act(Act::Over);
        assert_eq!(t.show(), "0-0 0-1 0-2 0-3 |  |  | ");
    }

    #[test]
    fn a_room_left_playing_is_picked_up() {
        let line = |id, song: &str| Line { id, from: album(&song[..1]), album: song[..1].into(), song: song.into(), index: 0, mine: false, stray: false };
        let mut t = T::new();
        t.act(Act::Set { similar: true, above: 9 });
        t.act(Act::Add { picks: vec![Pick { from: album("4"), at: Some(0) }], next: false });
        assert_eq!(t.id("4-0"), 10);
        let v = t.act(Act::Restore { played: vec![line(6, "0-0")], now: line(7, "0-1"), queue: vec![line(8, "0-2")], after: vec![line(9, "3-0")], radio: None, tuned: true });
        assert_eq!((t.show(), v["look"].as_bool()), ("0-0 | 0-1 | 0-2 4-0 | 3-0".into(), Some(true)));
        t.found(&["5-0"]);
        assert_eq!(t.show(), "0-0 | 0-1 | 0-2 4-0 | 3-0 5-0");
    }

    #[test]
    fn another_library_starts_with_nothing() {
        let mut t = T::new();
        t.act(Act::Song { album: "2".into(), song: "2-1".into() });
        let n = t.d.count;
        t.act(Act::Clear);
        assert_eq!((t.show(), t.d.radio.is_none(), t.d.wanted().is_none()), (" |  |  | ".into(), true, true));
        t.begin("0", 0);
        assert!(t.id("0-0") > n);
    }

    #[test]
    fn the_server_is_asked_once() {
        let mut t = T::new();
        t.begin("0", 0);
        assert_eq!(t.act(Act::Next)["look"], json!(false));
        assert!(t.d.wanted().is_some());
        let v = t.found(&["3-0", "3-1", "3-2", "3-3"]);
        assert!(t.d.wanted().is_none());
        assert_eq!((v["items"].as_array().unwrap().len(), t.act(Act::Next)["items"].as_array().unwrap().len()), (4, 4));
    }

    #[test]
    fn a_song_is_only_described_once() {
        let mut t = T::new();
        assert_eq!(t.begin("0", 0)["items"].as_array().unwrap().len(), 4);
        assert_eq!(t.act(Act::Next)["items"].as_array().unwrap().len(), 0);
    }
}
