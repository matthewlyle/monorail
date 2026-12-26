use crate::{Library, radio::{self, Ask, Dice}};
use std::collections::HashSet;

const WEEK: u64 = 7 * 24 * 3600;

/// Songs like `song` by other people, and none you played this week unless there's nothing else.
#[allow(clippy::too_many_arguments)]
pub(crate) fn choose(l: &Library, now: u64, song: &str, near: &[String], not: &HashSet<String>, last: &[String], only: Option<&HashSet<String>>, dice: &mut Dice) -> Vec<(String, String)> {
    let Some(a) = l.albums.iter().find(|a| l.tracks.get(&a.id).is_some_and(|t| t.iter().any(|t| t.id == song))) else { return vec![] };
    let recent = l.tracks.values().flatten().filter(|t| t.played.is_some_and(|at| at + WEEK > now)).map(|t| t.id.clone());
    let fresh: HashSet<String> = not.iter().cloned().chain(recent).collect();
    let mut ask = |not| radio::choose(l, &Ask { artist: &a.artist, own: 0, near, not, last, count: 25, only }, dice);
    let found = ask(&fresh);
    if found.is_empty() { ask(not) } else { found }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Album, Track};

    const NOW: u64 = 100 * 24 * 3600;

    /// Artists "x", "y", "z" and "w" play Rock, and "v" Jazz. Each has an album of six songs, "y-0" to "y-5".
    fn library() -> Library {
        let mut l = Library::default();
        for a in ["x", "y", "z", "w", "v"] {
            l.albums.push(Album { id: a.into(), title: a.into(), artist: a.into(), year: None, added: 0, played: None, thumb: None, letter: String::new(), genres: vec![if a == "v" { "Jazz" } else { "Rock" }.into()], lossless: false, released: None });
            l.tracks.insert(a.into(), (0..6).map(|n| Track { fans: 0, plays: 0, kbps: None, bytes: None, id: format!("{a}-{n}"), album: a.into(), title: String::new(), artist: None, disc: 1, number: n, ms: 0, part: "/p".into(), played: None }).collect());
        }
        l
    }
    fn pick(l: &Library, near: &[&str], not: &[&str], only: Option<&[&str]>) -> Vec<String> {
        let set = |l: &[&str]| l.iter().map(|s| s.to_string()).collect::<HashSet<_>>();
        choose(l, NOW, "x-5", &near.iter().map(|s| s.to_string()).collect::<Vec<_>>(), &set(not), &["x".into()], only.map(set).as_ref(), &mut Dice::new(7)).into_iter().map(|s| s.1).collect()
    }

    #[test]
    fn they_are_by_other_people_and_change_from_song_to_song() {
        let near: Vec<String> = ["y", "x", "z", "w", "v"].iter().flat_map(|a| (0..6).map(move |n| format!("{a}-{n}"))).collect();
        let got = pick(&library(), &near.iter().map(String::as_str).collect::<Vec<_>>(), &[], None);
        assert!(got.len() > 12 && got.iter().all(|s| !s.starts_with('x')));
        assert!(got[..12].windows(2).all(|w| w[0][..1] != w[1][..1]));
    }

    #[test]
    fn without_an_answer_they_share_a_genre() {
        let got = pick(&library(), &[], &[], None);
        assert!(got.len() == 3 && got.iter().all(|s| !s.starts_with('x') && !s.starts_with('v')));
    }

    #[test]
    fn what_played_this_week_waits_until_nothing_else_is_left() {
        let mut l = library();
        l.tracks.get_mut("y").unwrap()[0].played = Some(NOW - WEEK / 2);
        l.tracks.get_mut("z").unwrap()[0].played = Some(NOW - WEEK * 2);
        assert_eq!(pick(&l, &["y-0", "z-0"], &[], Some(&["y-0", "z-0"])), ["z-0"]);
        assert_eq!(pick(&l, &["y-0"], &[], Some(&["y-0"])), ["y-0"]);
        assert!(pick(&l, &["y-0"], &["y-0"], Some(&["y-0"])).is_empty());
    }

    #[test]
    fn without_a_connection_only_what_is_on_the_phone() {
        assert_eq!(pick(&library(), &[], &[], Some(&["v-1"])), ["v-1"]);
        assert!(pick(&library(), &[], &[], Some(&["x-1"])).is_empty());
    }
}
