//! What Home shows: records to pick up again, and records that are new.
use crate::{Album, Library};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

/// The last thing played from a record in this app.
#[derive(Clone, Serialize, Deserialize)]
pub struct Heard {
    pub at: u64,
    pub track: String,
    /// How many seconds into it.
    #[serde(default)]
    pub from: f64,
}

/// A radio played something from this record. That isn't choosing the record, so Home goes by what came before.
#[derive(Clone, Serialize, Deserialize)]
pub struct Aired {
    /// When the radio last did.
    pub at: u64,
    /// The last play Plex had that wasn't a radio's.
    pub before: Option<u64>,
}

impl Aired {
    /// Whether a play Plex has is one of the radio's.
    fn covers(&self, played: u64) -> bool { Some(played) > self.before && played <= self.at + 60 }
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Again {
    pub album: String,
    /// Where it was left, when that's partway through.
    pub track: Option<usize>,
    pub title: Option<String>,
    /// The second that song was left at, when it's known.
    pub from: f64,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct New {
    /// Several records by one artist that arrived together share one entry.
    pub albums: Vec<String>,
    pub artist: Option<String>,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Home {
    pub again: Vec<Again>,
    pub new: Vec<New>,
}

const TOGETHER: u64 = 3 * 24 * 3600;

pub fn last_played(a: &Album, heard: &HashMap<String, Heard>) -> Option<u64> {
    a.played.max(heard.get(&a.id).map(|h| h.at))
}

/// The last play Plex has that wasn't a radio's.
pub(crate) fn chosen(a: &Album, aired: &HashMap<String, Aired>) -> Option<u64> {
    match aired.get(&a.id) {
        Some(x) if a.played.is_some_and(|p| x.covers(p)) => x.before,
        _ => a.played,
    }
}

pub(crate) fn home(l: &Library, heard: &HashMap<String, Heard>, aired: &HashMap<String, Aired>, playing: Option<&str>) -> Home {
    let mut recent: Vec<_> = l.albums.iter().filter(|a| Some(a.id.as_str()) != playing)
        .filter_map(|a| chosen(a, aired).max(heard.get(&a.id).map(|h| h.at)).map(|at| (at, a))).collect();
    recent.sort_by(|a, b| b.0.cmp(&a.0));
    recent.truncate(9);
    let again: Vec<Again> = recent.iter().map(|(at, a)| {
        let tracks = l.tracks.get(&a.id).map_or(&[][..], |t| t);
        let here = heard.get(&a.id).filter(|h| h.at == *at).and_then(|h| Some((tracks.iter().position(|t| t.id == h.track)?, h.from)));
        let reached = here.map(|h| h.0).or_else(|| tracks.iter().enumerate().filter_map(|(i, t)| Some((t.played.filter(|p| !aired.get(&a.id).is_some_and(|x| x.covers(*p)))?, i))).max().map(|m| m.1));
        let from = here.map_or(0.0, |h| h.1);
        // Without a time, the first song is just the start, and the last means it was finished.
        let track = reached.filter(|i| from > 0.0 || *i > 0 && i + 1 < tracks.len());
        Again { album: a.id.clone(), title: track.map(|i| tracks[i].title.clone()), track, from }
    }).collect();

    let skip: HashSet<&str> = again.iter().map(|a| a.album.as_str()).chain(playing).collect();
    let mut latest: Vec<&Album> = l.albums.iter().filter(|a| !skip.contains(a.id.as_str())).collect();
    latest.sort_by(|a, b| b.added.cmp(&a.added));
    let (mut new, mut used) = (Vec::new(), HashSet::new());
    for a in &latest {
        if new.len() == 20 { break }
        if used.contains(a.id.as_str()) { continue }
        let group: Vec<&&Album> = latest.iter().filter(|b| b.artist == a.artist && a.added - b.added.min(a.added) <= TOGETHER && !used.contains(b.id.as_str())).collect();
        let stack = group.len() >= 3 && a.artist != "Various Artists";
        let albums: Vec<String> = if stack { group.iter().map(|b| b.id.clone()).collect() } else { vec![a.id.clone()] };
        if stack { used.extend(group.iter().map(|b| b.id.as_str())) } else { used.insert(a.id.as_str()); }
        new.push(New { albums, artist: stack.then(|| a.artist.clone()) });
    }
    Home { again, new }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Track;

    fn album(id: &str, artist: &str, added: u64, played: Option<u64>) -> Album {
        Album { id: id.into(), title: id.into(), artist: artist.into(), year: None, added, played, thumb: None, letter: String::new(), genres: vec![], lossless: false }
    }
    fn tracks(album: &str, played: &[Option<u64>]) -> (String, Vec<Track>) {
        let t = |(i, p): (usize, &Option<u64>)| Track { plays: 0, kbps: None, bytes: None, id: format!("{album}{i}"), album: album.into(), title: format!("song {i}"), artist: None, disc: 1, number: i as i64, ms: 0, part: "/p".into(), played: *p };
        (album.into(), played.iter().enumerate().map(t).collect())
    }
    fn library(albums: Vec<Album>, t: Vec<(String, Vec<Track>)>) -> Library {
        Library { albums, tracks: t.into_iter().collect(), ..Default::default() }
    }
    const DAY: u64 = 24 * 3600;

    #[test]
    fn a_record_left_partway_says_where() {
        let l = library(vec![album("a", "x", 0, Some(5))], vec![tracks("a", &[Some(4), Some(5), None])]);
        assert_eq!(home(&l, &HashMap::new(), &HashMap::new(), None).again, [Again { album: "a".into(), track: Some(1), title: Some("song 1".into()), from: 0.0 }]);
    }

    #[test]
    fn a_finished_record_starts_again() {
        let l = library(vec![album("a", "x", 0, Some(5))], vec![tracks("a", &[None, Some(5)])]);
        assert_eq!(home(&l, &HashMap::new(), &HashMap::new(), None).again[0].track, None);
    }

    #[test]
    fn what_was_heard_here_beats_older_plays_from_plex() {
        let l = library(vec![album("a", "x", 0, Some(5)), album("b", "x", 0, Some(7))], vec![tracks("a", &[None, Some(5), None, None])]);
        let heard = HashMap::from([("a".to_string(), Heard { at: 9, track: "a2".into(), from: 61.5 })]);
        let h = home(&l, &heard, &HashMap::new(), None);
        assert_eq!((h.again[0].album.as_str(), h.again[0].track, h.again[0].from), ("a", Some(2), 61.5));
    }

    #[test]
    fn the_last_song_left_partway_isnt_finished() {
        let l = library(vec![album("a", "x", 0, None)], vec![tracks("a", &[None, None])]);
        let left = |from| home(&l, &HashMap::from([("a".to_string(), Heard { at: 9, track: "a1".into(), from })]), &HashMap::new(), None).again[0].track;
        assert_eq!((left(30.0), left(0.0)), (Some(1), None));
    }

    #[test]
    fn a_radio_doesnt_bring_a_record_back() {
        let l = library(vec![album("a", "x", 0, Some(500)), album("b", "x", 0, Some(500)), album("c", "x", 0, Some(300))], vec![tracks("b", &[Some(500), Some(100), None])]);
        let aired = HashMap::from([("a".to_string(), Aired { at: 500, before: None }), ("b".to_string(), Aired { at: 500, before: Some(100) })]);
        let again = home(&l, &HashMap::new(), &aired, None).again;
        assert_eq!(again.iter().map(|a| (a.album.as_str(), a.track)).collect::<Vec<_>>(), [("c", None), ("b", Some(1))]);
    }

    #[test]
    fn a_record_chosen_after_a_radio_played_it_comes_back() {
        let l = library(vec![album("a", "x", 0, Some(900)), album("b", "x", 0, Some(500))], vec![]);
        let aired = ["a", "b"].map(|a| (a.to_string(), Aired { at: 500, before: None })).into();
        let heard = HashMap::from([("b".to_string(), Heard { at: 700, track: "b0".into(), from: 0.0 })]);
        assert_eq!(home(&l, &heard, &aired, None).again.iter().map(|a| a.album.as_str()).collect::<Vec<_>>(), ["a", "b"]);
    }

    #[test]
    fn the_playing_record_is_in_neither_section() {
        let l = library(vec![album("a", "x", 9, Some(5)), album("b", "y", 8, None)], vec![]);
        let h = home(&l, &HashMap::new(), &HashMap::new(), Some("a"));
        assert!(h.again.is_empty());
        assert_eq!(h.new, [New { albums: vec!["b".into()], artist: None }]);
    }

    #[test]
    fn three_records_that_arrived_together_share_a_stack() {
        let d = 100 * DAY;
        let l = library(vec![album("a", "x", d, None), album("b", "y", d - 5, None), album("c", "x", d - DAY, None), album("e", "x", d - 2 * DAY, None), album("f", "x", d - 9 * DAY, None)], vec![]);
        let h = home(&l, &HashMap::new(), &HashMap::new(), None);
        assert_eq!(h.new, [
            New { albums: vec!["a".into(), "c".into(), "e".into()], artist: Some("x".into()) },
            New { albums: vec!["b".into()], artist: None },
            New { albums: vec!["f".into()], artist: None },
        ]);
    }
}
