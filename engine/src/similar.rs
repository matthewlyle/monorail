//! Which record follows when the queue runs out.
use crate::{Album, Library, home::{Heard, last_played}};
use std::{cmp::Reverse, collections::{HashMap, HashSet}};

const WEEK: u64 = 7 * 24 * 3600;

/// The closest whole record by someone else that hasn't been played this week. `near` is what the server says
/// sounds closest, best first. After those come records that share the most genres. Only a library with nothing
/// else left gets something played recently. With `only`, nothing else is looked at, for playing without a connection.
pub(crate) fn choose(l: &Library, heard: &HashMap<String, Heard>, now: u64, seed: &str, not: &HashSet<String>, near: &[String], only: Option<&HashSet<String>>) -> Option<String> {
    let from = l.albums.iter().find(|a| a.id == seed)?;
    let ok = |a: &Album| a.id != seed && a.artist != from.artist && !not.contains(&a.id) && only.is_none_or(|o| o.contains(&a.id)) && l.tracks.get(&a.id).is_some_and(|t| t.len() > 3);
    let fresh = |a: &Album| last_played(a, heard).is_none_or(|at| at + WEEK < now);
    let shared = |a: &Album| a.genres.iter().filter(|g| from.genres.contains(g)).count();
    let known: HashMap<&str, &Album> = l.albums.iter().map(|a| (a.id.as_str(), a)).collect();
    let close: Vec<&Album> = near.iter().filter_map(|id| known.get(id.as_str()).copied()).filter(|a| ok(a)).collect();
    let mut alike: Vec<&Album> = l.albums.iter().filter(|a| ok(a)).collect();
    alike.sort_by_key(|a| (Reverse(shared(a)), a.year.unwrap_or(0).abs_diff(from.year.unwrap_or(0))));
    close.iter().find(|a| fresh(a))
        .or_else(|| alike.iter().find(|a| shared(a) > 0 && fresh(a)))
        .or_else(|| close.first())
        .or_else(|| alike.first())
        .map(|a| a.id.clone())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Track;

    const NOW: u64 = 100 * 24 * 3600;

    fn library(all: &[(&str, &str, u32, &[&str], usize)]) -> Library {
        let track = |i: usize| Track { plays: 0, kbps: None, bytes: None, id: i.to_string(), album: String::new(), title: String::new(), artist: None, disc: 1, number: i as i64, ms: 0, part: "/p".into(), played: None };
        Library {
            albums: all.iter().map(|(id, artist, year, genres, _)| Album { id: id.to_string(), title: id.to_string(), artist: artist.to_string(), year: Some(*year), added: 0, played: None, thumb: None, letter: String::new(), genres: genres.iter().map(|g| g.to_string()).collect(), lossless: false }).collect(),
            tracks: all.iter().map(|a| (a.0.to_string(), (0..a.4).map(track).collect())).collect(),
            ..Default::default()
        }
    }
    fn some() -> Library {
        library(&[("seed", "x", 2000, &["Rock", "Emo"], 9), ("same", "x", 2001, &["Rock", "Emo"], 9), ("single", "y", 2000, &["Rock", "Emo"], 2), ("rock", "z", 1980, &["Rock"], 9), ("emo", "w", 2002, &["Emo"], 9), ("jazz", "v", 2000, &["Jazz"], 9)])
    }
    fn pick(l: &Library, heard: &[(&str, u64)], not: &[&str], near: &[&str]) -> Option<String> {
        let heard = heard.iter().map(|(a, at)| (a.to_string(), Heard { at: *at, track: String::new(), from: 0.0 })).collect();
        choose(l, &heard, NOW, "seed", &not.iter().map(|s| s.to_string()).collect(), &near.iter().map(|s| s.to_string()).collect::<Vec<_>>(), None)
    }

    #[test]
    fn takes_the_nearest_whole_record_by_someone_else() {
        assert_eq!(pick(&some(), &[], &[], &["seed", "same", "single", "gone", "jazz", "rock"]).as_deref(), Some("jazz"));
    }

    #[test]
    fn passes_over_what_is_queued_or_was_played_this_week() {
        let l = some();
        assert_eq!(pick(&l, &[], &["jazz"], &["jazz", "rock"]).as_deref(), Some("rock"));
        assert_eq!(pick(&l, &[("jazz", NOW - WEEK / 2)], &[], &["jazz", "rock"]).as_deref(), Some("rock"));
        assert_eq!(pick(&l, &[("jazz", NOW - WEEK * 2)], &[], &["jazz", "rock"]).as_deref(), Some("jazz"));
    }

    #[test]
    fn without_an_answer_shared_genres_decide_then_the_year() {
        assert_eq!(pick(&some(), &[], &[], &[]).as_deref(), Some("emo"));
    }

    #[test]
    fn repeats_only_when_nothing_else_is_left() {
        let l = library(&[("seed", "x", 2000, &["Rock"], 9), ("rock", "z", 1980, &["Rock"], 9)]);
        assert_eq!(pick(&l, &[("rock", NOW)], &[], &["rock"]).as_deref(), Some("rock"));
        assert_eq!(pick(&l, &[], &["rock"], &["rock"]), None);
    }

    #[test]
    fn without_a_connection_only_what_is_on_the_phone() {
        let only = |l: &[&str]| choose(&some(), &HashMap::new(), NOW, "seed", &HashSet::new(), &[], Some(&l.iter().map(|s| s.to_string()).collect()));
        assert_eq!(only(&["jazz", "rock"]).as_deref(), Some("rock"));
        assert_eq!(only(&["seed", "same"]), None);
    }
}
