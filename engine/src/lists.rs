//! The order of every list, and what filters leave in it. The reply is ids, because the app already has the library.
use crate::{Album, Library, likes, search};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{cmp::Reverse, collections::{BTreeMap, HashMap, HashSet}};

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Of { Albums, Artists, Playlists, Collections, Collection, By }

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Sort { Artist, Title, Year, Added, Played }

/// Within genres or decades, any match counts. Between them, all must match.
#[derive(Default, Deserialize)]
#[serde(default)]
pub(crate) struct Filter { genres: HashSet<String>, decades: HashSet<u32>, unplayed: bool, lossless: bool, downloaded: bool }

#[derive(Deserialize)]
pub(crate) struct Ask {
    of: Of,
    /// The collection, or the artist.
    #[serde(default)]
    id: String,
    sort: Sort,
    #[serde(default)]
    filter: Filter,
    /// Albums that are wholly downloaded.
    #[serde(default)]
    have: HashSet<String>,
    /// Without a connection, the only albums there are.
    #[serde(default)]
    only: Option<HashSet<String>>,
    /// When playlists were last played in this app, which the server doesn't know.
    #[serde(default)]
    heard: HashMap<String, u64>,
}

#[derive(PartialEq, Eq, PartialOrd, Ord, Clone, Copy)]
enum Part { Genre, Decade, Unplayed, Lossless, Downloaded, None }

/// A name the way people look for it: accents and capitals don't matter, and 2 comes before 10.
#[derive(PartialEq, Eq, PartialOrd, Ord)]
enum Bit { Number(u128), Word(String) }
fn key(s: &str) -> (Vec<Bit>, String) {
    let mut out = Vec::new();
    for w in search::plain(s).split(' ') {
        let mut rest = w;
        while let Some(c) = rest.chars().next() {
            let digit = c.is_ascii_digit();
            let end = rest.find(|x: char| x.is_ascii_digit() != digit).unwrap_or(rest.len());
            let (a, b) = rest.split_at(end);
            out.push(match a.parse() { Ok(n) if digit => Bit::Number(n), _ => Bit::Word(a.into()) });
            rest = b;
        }
    }
    (out, s.into())
}

/// The letter something is under while scrolling quickly.
fn letter(s: &str) -> String { s.chars().next().filter(|c| c.is_alphabetic()).map_or("#".into(), |c| c.to_uppercase().collect()) }

fn decade(a: &Album) -> u32 { a.year.unwrap_or(0) / 10 * 10 }

/// Numbers first to last by `at`, largest first, and ties stay as they were.
fn latest<T>(l: &mut [T], at: impl Fn(&T) -> u64) { l.sort_by_key(|x| Reverse(at(x))) }

pub(crate) fn list(l: &Library, played: &dyn Fn(&Album) -> Option<u64>, q: &Ask) -> Value {
    let here = |id: &String| q.only.as_ref().is_none_or(|o| o.contains(id));
    let known: HashMap<&str, &Album> = l.albums.iter().map(|a| (a.id.as_str(), a)).collect();
    let when = |t: u64| if t == 0 { Value::Null } else { json!(t) };
    match q.of {
        Of::Albums | Of::By | Of::Collection => {
            let mut all: Vec<&Album> = if q.of == Of::Collection {
                l.collections.iter().find(|c| c.id == q.id).into_iter().flat_map(|c| &c.albums).filter_map(|id| known.get(id.as_str()).copied()).collect()
            } else { l.albums.iter().filter(|a| q.of == Of::Albums || a.artist == q.id).collect() };
            all.retain(|a| here(&a.id));
            let whole = all.len();
            // The library comes sorted by artist, and a collection in its own order, which also settles every tie.
            match q.sort {
                Sort::Artist => {}
                Sort::Title => all.sort_by_cached_key(|a| key(&a.title)),
                Sort::Year => latest(&mut all, |a| a.year.unwrap_or(0) as u64),
                Sort::Added => latest(&mut all, |a| a.added),
                Sort::Played => latest(&mut all, |a| played(a).unwrap_or(0)),
            }
            let f = &q.filter;
            let fits = |a: &Album, but: Part| (but == Part::Genre || f.genres.is_empty() || a.genres.iter().any(|g| f.genres.contains(g)))
                && (but == Part::Decade || f.decades.is_empty() || f.decades.contains(&decade(a)))
                && (but == Part::Unplayed || !f.unplayed || played(a).is_none())
                && (but == Part::Lossless || !f.lossless || a.lossless)
                && (but == Part::Downloaded || !f.downloaded || q.have.contains(&a.id));
            // Each choice, how many have it, and how many it would leave.
            let (mut genres, mut decades) = (BTreeMap::<&str, (usize, usize)>::new(), BTreeMap::<u32, usize>::new());
            let (mut unplayed, mut lossless, mut downloaded) = (0, 0, 0);
            for a in &all {
                for g in &a.genres { let e = genres.entry(g).or_default(); e.0 += 1; e.1 += fits(a, Part::Genre) as usize }
                if decade(a) > 0 { *decades.entry(decade(a)).or_default() += fits(a, Part::Decade) as usize }
                unplayed += (played(a).is_none() && fits(a, Part::Unplayed)) as usize;
                lossless += (a.lossless && fits(a, Part::Lossless)) as usize;
                downloaded += (q.have.contains(&a.id) && fits(a, Part::Downloaded)) as usize;
            }
            let mut genres: Vec<_> = genres.into_iter().collect();
            genres.sort_by_key(|g| Reverse(g.1.0));
            all.retain(|a| fits(a, Part::None));
            let marks: Vec<Value> = all.iter().map(|a| match q.sort {
                Sort::Artist => json!(a.letter),
                Sort::Title => json!(letter(&a.title)),
                Sort::Year => json!(a.year),
                Sort::Added => when(a.added),
                Sort::Played => when(played(a).unwrap_or(0)),
            }).collect();
            json!({ "ids": all.iter().map(|a| &a.id).collect::<Vec<_>>(), "marks": marks, "whole": whole,
                "genres": genres.iter().map(|g| (g.0, g.1.1)).collect::<Vec<_>>(), "decades": decades.iter().rev().collect::<Vec<_>>(), "unplayed": unplayed, "lossless": lossless, "downloaded": downloaded })
        }
        Of::Artists => {
            let (mut names, mut by): (Vec<&str>, HashMap<&str, Vec<&Album>>) = (Vec::new(), HashMap::new());
            for a in l.albums.iter().filter(|a| here(&a.id)) {
                by.entry(&a.artist).or_insert_with(|| { names.push(&a.artist); Vec::new() }).push(a);
            }
            let last = |n: &&str| by[n].iter().map(|a| if q.sort == Sort::Added { a.added } else { played(a).unwrap_or(0) }).max().unwrap_or(0);
            if q.sort != Sort::Artist { latest(&mut names, last) }
            let marks: Vec<Value> = names.iter().map(|n| if q.sort == Sort::Artist { json!(by[n][0].letter) } else { when(last(n)) }).collect();
            json!({ "whole": names.len(), "ids": names, "marks": marks })
        }
        Of::Playlists | Of::Collections => {
            let mut all: Vec<(&str, &str, u64)> = if q.of == Of::Playlists {
                l.playlists.iter().map(|p| (p.id.as_str(), p.title.as_str(), if q.sort == Sort::Added { p.added } else { p.played.max(q.heard.get(&p.id).copied()).unwrap_or(0) })).collect()
            } else {
                // A collection was last played when any of its albums was.
                l.collections.iter().filter(|c| c.albums.iter().any(here)).map(|c| (c.id.as_str(), c.title.as_str(), if q.sort == Sort::Added { c.added } else { c.albums.iter().filter_map(|a| played(known.get(a.as_str())?)).max().unwrap_or(0) })).collect()
            };
            all.sort_by_cached_key(|x| key(x.1));
            let dated = q.sort == Sort::Added || q.sort == Sort::Played;
            if dated { latest(&mut all, |x| x.2) }
            all.sort_by_key(|x| x.0 != likes::ID);
            json!({ "whole": all.len(), "ids": all.iter().map(|x| x.0).collect::<Vec<_>>(), "marks": all.iter().map(|x| if dated { when(x.2) } else { json!(letter(x.1)) }).collect::<Vec<_>>() })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Playlist, Track};

    fn library() -> Library {
        let mut l = Library::default();
        for (id, title, artist, year, genres, lossless, n) in [("1", "Album 10", "A", 1999, vec!["Rock"], true, 9), ("2", "Älbum 2", "A", 2004, vec!["Rock", "Pop"], false, 2), ("3", "zebra", "B", 2001, vec!["Pop"], true, 9), ("4", "2112", "C", 1976, vec!["Rock"], true, 9)] {
            l.albums.push(Album { id: id.into(), title: title.into(), artist: artist.into(), year: Some(year), added: id.parse().unwrap(), played: None, thumb: None, letter: artist.into(), genres: genres.into_iter().map(Into::into).collect(), lossless });
            l.tracks.insert(id.into(), (0..n).map(|i| Track { plays: 0, kbps: None, bytes: None, id: format!("{id}-{i}"), album: id.into(), title: String::new(), artist: None, disc: 1, number: i, ms: 0, part: "/p".into(), played: None }).collect());
        }
        l.playlists = ["b", "a"].map(|t| Playlist { id: t.into(), title: t.into(), played: None, added: 0, tracks: vec![] }).into();
        l
    }
    fn ask(q: &str) -> Value { list(&library(), &|a| (a.id == "3").then_some(50), &serde_json::from_str(q).unwrap()) }
    fn ids(q: &str) -> String { ask(q)["ids"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect::<Vec<_>>().join(" ") }

    #[test]
    fn names_sort_the_way_people_read_them() {
        assert_eq!(ids(r#"{"of":"albums","sort":"title"}"#), "4 2 1 3");
        assert_eq!(ask(r#"{"of":"albums","sort":"title"}"#)["marks"][0], json!("#"));
    }

    #[test]
    fn newest_and_last_played_come_first() {
        assert_eq!(ids(r#"{"of":"albums","sort":"year"}"#), "2 3 1 4");
        assert_eq!(ids(r#"{"of":"albums","sort":"played"}"#), "3 1 2 4");
        assert_eq!(ids(r#"{"of":"artists","sort":"added"}"#), "C B A");
        assert_eq!(ids(r#"{"of":"playlists","sort":"played"}"#), "a b");
        assert_eq!(ids(r#"{"of":"playlists","sort":"played","heard":{"b":9}}"#), "b a");
    }

    #[test]
    fn choices_say_what_they_would_leave() {
        let v = ask(r#"{"of":"albums","sort":"artist","filter":{"genres":["Rock"],"lossless":true}}"#);
        assert_eq!(v["ids"], json!(["1", "4"]));
        assert_eq!(v["genres"], json!([["Rock", 2], ["Pop", 1]]));
        assert_eq!(v["decades"], json!([[2000, 0], [1990, 1], [1970, 1]]));
        assert_eq!((&v["unplayed"], &v["lossless"], &v["whole"]), (&json!(2), &json!(2), &json!(4)));
    }

    #[test]
    fn missing_albums_are_left_out() {
        assert_eq!(ids(r#"{"of":"albums","sort":"artist","only":["2","4"]}"#), "2 4");
        assert_eq!(ids(r#"{"of":"artists","sort":"artist","only":["2","4"]}"#), "A C");
        assert_eq!(ids(r#"{"of":"by","id":"A","sort":"year"}"#), "2 1");
    }
}
