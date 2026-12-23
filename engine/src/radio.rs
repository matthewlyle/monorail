//! Which songs a radio plays. An artist's comes back to them every few songs. A song's wanders further.
use crate::{Album, Library, Track};
use std::{cmp::Reverse, collections::{HashMap, HashSet, VecDeque}};

pub(crate) struct Dice(u64);
impl Dice {
    pub fn new(seed: u64) -> Self { Dice(seed | 1) }
    pub fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 16) as usize % n.max(1)
    }
}

type Song<'a> = (&'a Album, &'a Track);

/// Skits and other bits under a minute don't belong. Some songs have no length.
fn whole(t: &Track) -> bool { t.ms == 0 || t.ms >= 60_000 }

/// An artist's songs, most played first, and in no order among the ones played equally. With `only`, just the ones in it.
pub(crate) fn by<'a>(l: &'a Library, artist: &str, only: Option<&HashSet<String>>, dice: &mut Dice) -> Vec<Song<'a>> {
    let mut all: Vec<(usize, Song)> = l.albums.iter().filter(|a| a.artist == artist)
        .flat_map(|a| l.tracks.get(&a.id).into_iter().flatten().map(move |t| (a, t)))
        .filter(|(_, t)| only.is_none_or(|o| o.contains(&t.id))).map(|s| (dice.below(1 << 20), s)).collect();
    if all.iter().any(|(_, (_, t))| whole(t)) { all.retain(|(_, (_, t))| whole(t)); }
    all.sort_by_key(|(n, (_, t))| (Reverse(t.plays), *n));
    all.into_iter().map(|s| s.1).collect()
}

/// One near the front of the list, but not always the same one.
pub(crate) fn early<'a>(songs: &[Song<'a>], dice: &mut Dice) -> Option<Song<'a>> {
    songs.get(dice.below(songs.len().min(12))).copied()
}

pub(crate) struct Ask<'a> {
    pub artist: &'a str,
    /// A song's radio, not an artist's.
    pub song: bool,
    /// Songs that sound alike, closest first.
    pub near: &'a [String],
    /// Songs it has had already.
    pub not: &'a HashSet<String>,
    /// Who the songs before these are by, latest last.
    pub last: &'a [String],
    pub count: usize,
    /// The only songs it may pick, for playing without a connection.
    pub only: Option<&'a HashSet<String>>,
}

/// The next songs, as album and song. Never the same song twice, and never two in a row by one artist while there's anyone else.
pub(crate) fn choose(l: &Library, q: &Ask, dice: &mut Dice) -> Vec<(String, String)> {
    let mut had = q.not.clone();
    let mut mine = by(l, q.artist, q.only, dice);
    mine.retain(|(_, t)| !had.contains(&t.id));
    let near: HashSet<&str> = q.near.iter().map(String::as_str).collect();
    let known: HashMap<&str, Song> = l.albums.iter().flat_map(|a| l.tracks.get(&a.id).into_iter().flatten().map(move |t| (a, t)))
        .filter(|(_, t)| near.contains(t.id.as_str())).map(|s| (s.1.id.as_str(), s)).collect();
    let fits = |(a, t): &Song| a.artist != q.artist && whole(t) && !q.not.contains(&t.id) && q.only.is_none_or(|o| o.contains(&t.id));
    let mut others: Vec<Song> = q.near.iter().filter_map(|id| known.get(id.as_str()).copied()).filter(fits).collect();
    if others.len() < q.count {
        // Too few sound alike, or the server can't say, so songs from the same genres fill it up.
        let genres: HashSet<&String> = l.albums.iter().filter(|a| a.artist == q.artist).flat_map(|a| &a.genres).collect();
        let mut alike: Vec<(Reverse<usize>, usize, Song)> = l.albums.iter().filter_map(|a| {
            let shared = a.genres.iter().filter(|g| genres.contains(g)).count();
            // Without a connection, anything that's here is better than silence.
            if shared == 0 && q.only.is_none() { return None }
            let t: Vec<&Track> = l.tracks.get(&a.id)?.iter().filter(|t| q.only.is_none_or(|o| o.contains(&t.id))).collect();
            let t = t.get(dice.below(t.len()))?;
            Some((Reverse(shared), dice.below(1 << 20), (a, *t)))
        }).filter(|x| fits(&x.2)).collect();
        alike.sort_by_key(|x| (x.0, x.1));
        others.extend(alike.into_iter().map(|x| x.2));
    }
    let every = if q.song { 9 } else { 4 };
    let mut last: VecDeque<&str> = q.last.iter().map(String::as_str).collect();
    let mut out = Vec::new();
    while out.len() < q.count {
        others.retain(|(_, t)| !had.contains(&t.id));
        mine.retain(|(_, t)| !had.contains(&t.id));
        while last.len() > 4 { last.pop_front(); }
        let turn = (out.len() + 1) % every == 0 && last.back() != Some(&q.artist);
        let theirs = || others.iter().filter(|(a, _)| !last.contains(&a.artist.as_str())).take(8).copied().collect::<Vec<_>>();
        let apart = || others.iter().filter(|(a, _)| last.back() != Some(&a.artist.as_str())).take(8).copied().collect::<Vec<_>>();
        let pick = if turn { early(&mine, dice) } else { None }
            .or_else(|| early(&theirs(), dice)).or_else(|| early(&apart(), dice))
            .or_else(|| early(&mine, dice)).or_else(|| early(&others, dice));
        let Some((a, t)) = pick else { break };
        had.insert(t.id.clone());
        last.push_back(&a.artist);
        out.push((a.id.clone(), t.id.clone()));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Ten artists with two albums of six songs. Song "3-1-4" is the fifth on the second album by artist 3.
    fn library() -> Library {
        let mut l = Library::default();
        for a in 0..10 { for b in 0..2 {
            let id = format!("{a}-{b}");
            l.albums.push(Album { id: id.clone(), title: id.clone(), artist: a.to_string(), year: None, added: 0, played: None, thumb: None, letter: String::new(), genres: vec![if a < 5 { "Rock" } else { "Jazz" }.into()], lossless: false });
            l.tracks.insert(id.clone(), (0..6).map(|n| Track { plays: 0, kbps: None, bytes: None, id: format!("{id}-{n}"), album: id.clone(), title: String::new(), artist: None, disc: 1, number: n, ms: 0, part: "/p".into(), played: None }).collect());
        } }
        l
    }
    fn near(of: std::ops::Range<usize>) -> Vec<String> { (0..6).flat_map(|n| of.clone().map(move |a| format!("{a}-0-{n}"))).collect() }
    fn run(l: &Library, song: bool, near: &[String], not: &HashSet<String>, last: &[String], count: usize, dice: u64) -> Vec<String> {
        choose(l, &Ask { artist: "0", song, near, not, last, count, only: None }, &mut Dice::new(dice)).into_iter().map(|x| x.1).collect()
    }
    fn who(s: &str) -> &str { s.split('-').next().unwrap() }

    #[test]
    fn never_repeats_a_song_or_an_artist_straight_away() {
        let l = library();
        for d in 1..200 {
            let not = HashSet::from(["0-0-0".to_string()]);
            let r = run(&l, d % 2 == 0, &near(0..8), &not, &["0".into()], 25, d * 7919);
            assert_eq!(r.len(), 25);
            assert_eq!(r.iter().collect::<HashSet<_>>().len(), 25);
            assert!(!r.contains(&"0-0-0".to_string()) && who(&r[0]) != "0");
            assert!(r.windows(2).all(|w| who(&w[0]) != who(&w[1])), "{r:?}");
        }
    }

    #[test]
    fn an_artists_comes_back_to_them_more_often_than_a_songs() {
        let l = library();
        let count = |song| run(&l, song, &near(0..8), &HashSet::new(), &["0".into()], 25, 99).iter().filter(|s| who(s) == "0").count();
        assert_eq!((count(false), count(true)), (6, 2));
    }

    #[test]
    fn without_the_server_it_goes_by_genre() {
        let r = run(&library(), false, &[], &HashSet::new(), &["0".into()], 8, 5);
        assert_eq!(r.len(), 8);
        assert!(r.iter().all(|s| who(s) < "5"), "{r:?}");
    }

    #[test]
    fn with_nobody_else_it_plays_the_artist() {
        let mut l = library();
        l.albums.retain(|a| a.artist == "0");
        assert_eq!(run(&l, false, &[], &HashSet::new(), &["0".into()], 25, 5).len(), 12);
    }

    #[test]
    fn without_a_connection_it_keeps_to_whats_here() {
        let l = library();
        let here: HashSet<String> = ["0-0-1", "3-1-4", "4-0-2", "8-1-5"].map(String::from).into();
        let r = choose(&l, &Ask { artist: "0", song: false, near: &near(0..8), not: &HashSet::new(), last: &["0".into()], count: 25, only: Some(&here) }, &mut Dice::new(5));
        assert_eq!(r.into_iter().map(|x| x.1).collect::<HashSet<_>>(), here);
        assert!(by(&l, "0", Some(&here), &mut Dice::new(3)).iter().all(|(_, t)| t.id == "0-0-1"));
    }

    #[test]
    fn leaves_out_skits() {
        let mut l = library();
        for t in l.tracks.values_mut().flatten() { t.ms = if t.number == 0 { 20_000 } else { 200_000 }; }
        assert!(run(&l, false, &near(0..8), &HashSet::new(), &["0".into()], 40, 5).iter().all(|s| !s.ends_with("-0")));
        for t in l.tracks.values_mut().flatten() { t.ms = 20_000; }
        assert!(early(&by(&l, "0", None, &mut Dice::new(3)), &mut Dice::new(3)).is_some());
    }

    #[test]
    fn favours_what_you_play() {
        let mut l = library();
        for t in l.tracks.get_mut("0-1").unwrap() { t.plays = 3; }
        assert!(by(&l, "0", None, &mut Dice::new(3))[..6].iter().all(|(a, _)| a.id == "0-1"));
    }
}
