//! What someone chose to keep on their phone: the songs that means, and the files that can go.
//! The app fetches the files, and says which it has each time.
use crate::{Library, Track, likes, read, save};
use serde::{Deserialize, Deserializer, Serialize};
use std::{collections::{HashMap, HashSet}, path::PathBuf};

/// An album, a playlist, one song of an album, or an artist's radio, whose id is their name.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Want {
    #[serde(default)]
    pub playlist: bool,
    pub id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub song: Option<String>,
    // Files from older versions can have null here.
    #[serde(default, deserialize_with = "or_not")]
    pub radio: bool,
}
fn or_not<'a, D: Deserializer<'a>>(d: D) -> Result<bool, D::Error> { Ok(Option::deserialize(d)?.unwrap_or(false)) }

/// A radio's songs, as album and song. The old ones stay until all the new ones are here.
#[derive(Clone, Default, Serialize, Deserialize)]
struct Picks { songs: Vec<(String, String)>, #[serde(default, skip_serializing_if = "Option::is_none")] old: Option<Vec<(String, String)>> }

#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
pub(crate) enum Act {
    Open { folder: Option<PathBuf> },
    Look,
    Check,
    Add { want: Want },
    Remove { want: Want },
    Landed,
    /// There's no space left, so a radio's old song makes room for a new one.
    Swap,
}

/// The songs that are here, and those whose files are in use just now.
#[derive(Deserialize)]
pub(crate) struct Here { have: HashSet<String>, #[serde(default)] hold: HashSet<String> }

#[derive(Serialize)]
struct Line<'a> { #[serde(flatten)] want: &'a Want, songs: Vec<&'a Track>, old: Vec<&'a Track> }

#[derive(Serialize)]
struct Lines<'a> {
    wants: Vec<Line<'a>>,
    /// Songs picked one at a time, newest first. One that also comes with an album or playlist is left to that.
    picked: Vec<&'a Track>,
    /// Songs that come with something else, so they can't be removed one at a time. A radio doesn't count for one that was picked too.
    covered: HashSet<&'a str>,
}

#[derive(Serialize)]
pub(crate) struct Reply<'a> {
    /// Left out when nothing about it has changed.
    lines: Option<Lines<'a>>,
    kept: HashSet<&'a str>,
    some: HashSet<&'a str>,
    whole: HashSet<&'a str>,
    drop: Vec<String>,
}

#[derive(Default)]
pub(crate) struct Keep { folder: Option<PathBuf>, wants: Vec<Want>, radios: HashMap<String, Picks> }

fn find<'a>(l: &'a Library, picks: &[(String, String)]) -> Vec<&'a Track> {
    picks.iter().filter_map(|(a, s)| l.tracks.get(a)?.iter().find(|t| t.id == *s)).collect()
}

impl Keep {
    fn songs<'a>(&self, l: &'a Library, w: &Want) -> Vec<&'a Track> {
        if w.playlist { return l.playlists.iter().find(|p| p.id == w.id).map_or(vec![], |p| p.tracks.iter().collect()) }
        if w.radio { return self.radios.get(&w.id).map_or(vec![], |p| find(l, &p.songs)) }
        l.tracks.get(&w.id).map_or(vec![], |t| t.iter().filter(|t| w.song.as_ref().is_none_or(|s| *s == t.id)).collect())
    }
    fn old<'a>(&self, l: &'a Library, w: &Want) -> Vec<&'a Track> {
        self.radios.get(&w.id).filter(|_| w.radio).and_then(|p| p.old.as_ref()).map_or(vec![], |o| find(l, o))
    }
    fn needed<'a>(&self, l: &'a Library) -> HashSet<&'a str> {
        self.wants.iter().flat_map(|w| [self.songs(l, w), self.old(l, w)].concat()).map(|t| t.id.as_str()).collect()
    }

    fn save(&self) {
        let Some(f) = &self.folder else { return };
        let _ = std::fs::create_dir_all(f);
        let _ = save(&f.join("radios.json"), &self.radios);
        let _ = save(&f.join("wants.json"), &self.wants);
    }

    /// What nothing needs. Nothing goes while the library is missing something you chose, because it may be back.
    fn spare(&self, l: &Library, h: &Here) -> Vec<String> {
        let there = |w: &Want| !self.songs(l, w).is_empty() || w.song.is_some() && l.tracks.contains_key(&w.id) || w.playlist && w.id == likes::ID;
        if !self.wants.iter().all(there) { return vec![] }
        let needed = self.needed(l);
        h.have.iter().filter(|id| !needed.contains(id.as_str()) && !h.hold.contains(*id)).cloned().collect()
    }

    fn tidy(&mut self, l: &Library, h: &Here) -> bool {
        let done: Vec<String> = self.wants.iter().filter(|w| w.radio && self.radios.get(&w.id).is_some_and(|p| p.old.is_some()))
            .filter(|w| { let s = self.songs(l, w); !s.is_empty() && s.iter().all(|t| h.have.contains(&t.id)) }).map(|w| w.id.clone()).collect();
        for id in &done { self.radios.get_mut(id).unwrap().old = None }
        if !done.is_empty() { self.save() }
        !done.is_empty()
    }

    fn swap(&mut self, l: &Library, h: &Here) -> Vec<String> {
        for w in self.wants.clone().iter().filter(|w| w.radio) {
            while let Some((_, id)) = self.radios.get_mut(&w.id).and_then(|p| p.old.as_mut()?.pop()) {
                if h.have.contains(&id) && !h.hold.contains(&id) && !self.needed(l).contains(id.as_str()) { self.save(); return vec![id] }
            }
        }
        vec![]
    }

    fn remove(&mut self, l: &Library, h: &Here, w: &Want) -> Vec<String> {
        let whole = !w.playlist && !w.radio && w.song.is_none() && self.songs(l, w).iter().all(|t| h.have.contains(&t.id));
        // Stopping a radio's new songs goes back to the old ones. New ones that took an old one's place stay.
        let now = self.songs(l, w);
        if let Some(was) = self.radios.get(&w.id).filter(|_| w.radio).and_then(|p| p.old.clone()) {
            let spare = now.len().saturating_sub(was.len());
            let new: Vec<_> = now.iter().filter(|t| h.have.contains(&t.id) && !was.iter().any(|x| x.1 == t.id)).take(spare).map(|t| (t.album.clone(), t.id.clone())).collect();
            if !was.is_empty() || !new.is_empty() {
                self.radios.insert(w.id.clone(), Picks { songs: [was, new].concat(), old: None });
                return self.let_go(l, h, now);
            }
        }
        // Removing a whole album takes the songs picked from it too. Stopping one on its way leaves those.
        let (gone, rest): (Vec<_>, Vec<_>) = std::mem::take(&mut self.wants).into_iter().partition(|x| x == w || whole && x.song.is_some() && x.id == w.id);
        self.wants = rest;
        let songs = gone.iter().flat_map(|w| [self.songs(l, w), self.old(l, w)].concat()).collect();
        if w.radio { self.radios.remove(&w.id); }
        self.let_go(l, h, songs)
    }
    fn let_go(&self, l: &Library, h: &Here, songs: Vec<&Track>) -> Vec<String> {
        self.save();
        let needed = self.needed(l);
        let mut out: Vec<String> = songs.iter().filter(|t| !needed.contains(t.id.as_str()) && h.have.contains(&t.id) && !h.hold.contains(&t.id)).map(|t| t.id.clone()).collect();
        out.sort();
        out.dedup();
        out
    }

    pub fn radio(&self, artist: &str) -> (Option<PathBuf>, HashSet<String>) {
        (self.folder.clone(), self.radios.get(artist).map_or(HashSet::new(), |p| p.songs.iter().map(|x| x.1.clone()).collect()))
    }
    /// False when another library was opened while they were being picked, or the radio was removed.
    pub fn tune(&mut self, artist: &str, at: &Option<PathBuf>, songs: Vec<(String, String)>) -> bool {
        let w = Want { playlist: false, id: artist.into(), song: None, radio: true };
        let (again, was) = (self.wants.contains(&w), self.radios.get(artist).map(|p| p.songs.clone()));
        if *at != self.folder || songs.is_empty() || again != was.is_some() { return false }
        self.radios.insert(artist.into(), Picks { songs, old: was });
        if !again { self.wants.push(w) }
        self.save();
        true
    }

    pub fn act<'a>(&'a mut self, l: &'a Library, a: Act, h: &Here) -> Reply<'a> {
        let quiet = matches!(a, Act::Landed);
        let mut tidied = false;
        let drop = match a {
            Act::Open { folder } => {
                self.wants = folder.as_ref().and_then(|f| read(&f.join("wants.json"))).unwrap_or_default();
                self.radios = folder.as_ref().and_then(|f| read(&f.join("radios.json"))).unwrap_or_default();
                self.folder = folder;
                vec![]
            }
            Act::Look => vec![],
            Act::Add { want } => {
                if !self.wants.contains(&want) { self.wants.push(want); self.save() }
                vec![]
            }
            Act::Remove { want } => self.remove(l, h, &want),
            Act::Swap => self.swap(l, h),
            Act::Check => { self.tidy(l, h); self.spare(l, h) }
            Act::Landed => { tidied = self.tidy(l, h); if tidied { self.spare(l, h) } else { vec![] } }
        };
        let all: Vec<_> = self.wants.iter().map(|w| (w, self.songs(l, w))).collect();
        let kept: HashSet<&str> = all.iter().flat_map(|x| &x.1).filter(|t| h.have.contains(&t.id)).map(|t| t.id.as_str()).collect();
        let mut by: HashMap<&str, HashSet<&str>> = HashMap::new();
        for t in all.iter().flat_map(|x| &x.1).filter(|t| kept.contains(t.id.as_str())) { by.entry(&t.album).or_default().insert(&t.id); }
        let whole = by.iter().filter(|(a, s)| l.tracks.get(**a).is_some_and(|t| s.len() >= t.len())).map(|x| *x.0).collect();
        let some = by.into_keys().collect();
        let lines = (!quiet || tidied).then(|| {
            let picked: HashSet<&str> = self.wants.iter().filter_map(|w| w.song.as_deref()).collect();
            let ids = |radios: bool| all.iter().filter(move |x| x.0.song.is_none() && x.0.radio == radios).flat_map(|x| &x.1).map(|t| t.id.as_str());
            let mut covered: HashSet<&str> = ids(false).collect();
            let picked_tracks = all.iter().rev().filter(|x| x.0.song.is_some()).flat_map(|x| &x.1).filter(|t| !covered.contains(t.id.as_str())).copied().collect();
            covered.extend(ids(true).filter(|id| !picked.contains(id)));
            Lines { picked: picked_tracks, covered, wants: all.iter().map(|(w, s)| Line { want: w, songs: s.clone(), old: self.old(l, w) }).collect() }
        });
        Reply { lines, kept, some, whole, drop }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};

    fn library() -> Library {
        let song = |id: &str| json!({ "id": id, "album": id[..1].to_uppercase(), "title": id, "artist": null, "disc": 1, "number": 1, "ms": 1, "part": id });
        serde_json::from_value(json!({ "server": "", "section": "", "albums": [], "tracks": { "A": [song("a1"), song("a2"), song("a3")], "B": [song("b1"), song("b2")] },
            "playlists": [{ "id": "P", "title": "P", "tracks": [song("a1"), song("b1")] }] })).unwrap()
    }
    fn tell(k: &mut Keep, l: &Library, act: Value, have: &str) -> Value {
        let set = |s: &str| s.split_whitespace().map(String::from).collect::<HashSet<_>>();
        let (have, hold) = have.split_once('/').unwrap_or((have, ""));
        serde_json::to_value(k.act(l, serde_json::from_value(act).unwrap(), &Here { have: set(have), hold: set(hold) })).unwrap()
    }
    fn list(v: &Value) -> String {
        let mut l: Vec<&str> = v.as_array().unwrap().iter().map(|x| x.as_str().or(x["id"].as_str()).unwrap()).collect();
        l.sort();
        l.join(" ")
    }
    fn add(k: &mut Keep, l: &Library, want: Value) { tell(k, l, json!({ "do": "add", "want": want }), ""); }
    fn radio(k: &mut Keep, songs: &[(&str, &str)]) -> bool { k.tune("X", &None, songs.iter().map(|x| (x.0.into(), x.1.into())).collect()) }

    #[test]
    fn only_songs_nothing_else_needs_go() {
        let (mut k, l) = (Keep::default(), library());
        add(&mut k, &l, json!({ "id": "A" }));
        add(&mut k, &l, json!({ "id": "P", "playlist": true }));
        let v = tell(&mut k, &l, json!({ "do": "remove", "want": { "id": "A" } }), "a1 a2 a3 b1 / a3");
        assert_eq!((list(&v["drop"]), list(&v["kept"]), list(&v["some"]), list(&v["whole"])), ("a2".into(), "a1 b1".into(), "A B".into(), "".into()));
    }

    #[test]
    fn a_whole_album_takes_its_picked_songs_along() {
        let l = library();
        for (have, left) in [("a1 a2 a3", ""), ("a1 a2", "A")] {
            let mut k = Keep::default();
            add(&mut k, &l, json!({ "id": "A" }));
            add(&mut k, &l, json!({ "id": "A", "song": "a1" }));
            assert_eq!(list(&tell(&mut k, &l, json!({ "do": "remove", "want": { "id": "A" } }), have)["lines"]["wants"]), left);
        }
    }

    #[test]
    fn a_picked_song_is_left_to_an_album_but_not_to_a_radio() {
        let (mut k, l) = (Keep::default(), library());
        for s in ["a1", "b2"] { add(&mut k, &l, json!({ "id": s[..1].to_uppercase(), "song": s })) }
        assert!(radio(&mut k, &[("B", "b2"), ("A", "a2")]));
        add(&mut k, &l, json!({ "id": "P", "playlist": true }));
        let v = tell(&mut k, &l, json!({ "do": "look" }), "");
        assert_eq!((list(&v["lines"]["picked"]), list(&v["lines"]["covered"])), ("b2".into(), "a1 a2 b1".into()));
    }

    #[test]
    fn a_radios_old_songs_stay_until_the_new_ones_are_here() {
        let (mut k, l) = (Keep::default(), library());
        assert!(radio(&mut k, &[("A", "a1"), ("A", "a2")]));
        assert!(radio(&mut k, &[("B", "b1"), ("A", "a2")]));
        let v = tell(&mut k, &l, json!({ "do": "landed" }), "a1 a2");
        assert!(v["lines"].is_null() && v["drop"] == json!([]));
        assert_eq!(list(&tell(&mut k, &l, json!({ "do": "landed" }), "a1 a2 b1")["drop"]), "a1");
    }

    #[test]
    fn with_no_space_an_old_song_makes_room() {
        let (mut k, l) = (Keep::default(), library());
        radio(&mut k, &[("A", "a1"), ("A", "a2"), ("A", "a3")]);
        radio(&mut k, &[("B", "b1"), ("A", "a3"), ("B", "b2")]);
        assert_eq!(list(&tell(&mut k, &l, json!({ "do": "swap" }), "a1 a2 a3 / a2")["drop"]), "a1");
        assert_eq!(list(&tell(&mut k, &l, json!({ "do": "swap" }), "a2 a3")["drop"]), "");
    }

    #[test]
    fn stopping_a_radios_new_songs_goes_back_to_the_old_ones() {
        let (mut k, l) = (Keep::default(), library());
        radio(&mut k, &[("A", "a1"), ("A", "a2")]);
        radio(&mut k, &[("B", "b1"), ("B", "b2")]);
        let stop = json!({ "do": "remove", "want": { "id": "X", "radio": true } });
        let v = tell(&mut k, &l, stop.clone(), "a1 a2 b1");
        assert_eq!((list(&v["drop"]), list(&v["kept"])), ("b1".into(), "a1 a2".into()));
        assert_eq!(list(&tell(&mut k, &l, stop, "a1 a2")["drop"]), "a1 a2");
    }

    #[test]
    fn nothing_goes_while_the_library_is_missing_something() {
        let (mut k, mut l) = (Keep::default(), library());
        add(&mut k, &l, json!({ "id": "A" }));
        add(&mut k, &l, json!({ "id": "B", "song": "b2" }));
        let a = l.tracks.remove("A").unwrap();
        assert_eq!(list(&tell(&mut k, &l, json!({ "do": "check" }), "a1 b1 b2")["drop"]), "");
        l.tracks.insert("A".into(), a);
        l.tracks.get_mut("B").unwrap().pop();
        assert_eq!(list(&tell(&mut k, &l, json!({ "do": "check" }), "a1 b1 b2")["drop"]), "b1 b2");
    }

    #[test]
    fn what_the_apps_saved_before_still_opens() {
        let d = std::env::temp_dir().join(format!("tinytunes-keep-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        std::fs::write(d.join("wants.json"), r#"[{"playlist":false,"id":"A","song":"a1"},{"id":"X","radio":true},{"playlist":true,"id":"P","radio":null}]"#).unwrap();
        std::fs::write(d.join("radios.json"), r#"{"X":{"songs":[["B","b1"]],"old":[["A","a2"]]}}"#).unwrap();
        let (mut k, l) = (Keep::default(), library());
        let v = tell(&mut k, &l, json!({ "do": "open", "folder": d }), "");
        assert_eq!(list(&v["lines"]["wants"]), "A P X");
        assert_eq!(v["lines"]["wants"][1]["old"][0]["id"], "a2");
        std::fs::remove_dir_all(d).unwrap();
    }
}
