//! Finds records, artists, songs, playlists and collections as you type. Everything is in memory, so each letter gets its answer at once.
use crate::{Album, Library, Playlist, Track};
use serde::Serialize;

#[derive(Clone, Copy, PartialEq, Debug, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind { Artist, Record, Song, Playlist, Collection }

#[derive(Clone, Serialize)]
pub struct Hit {
    pub kind: Kind,
    /// An artist has their name here.
    pub id: String,
    pub title: String,
    /// The album whose cover it shows. A song is on this one.
    pub album: String,
    /// How many records or songs are in it. For a song, its place on the record.
    pub n: usize,
}

struct Row { hit: Hit, name: Name, artist: Name, boost: f32 }

/// A name the way people type it: "A$AP Rocky" is "asap rocky", and "Beyoncé" is "beyonce".
struct Name { words: String, joined: String }

impl Name {
    fn new(s: &str) -> Self {
        let words = plain(s);
        Name { joined: words.replace(' ', ""), words }
    }

    /// 4 is the whole name, 3 its start, 2 the start of a word, 1 anywhere in it.
    fn score(&self, q: &Name) -> f32 {
        let (w, q1) = (self.words.as_str(), q.words.as_str());
        if w == q1 { return 4.0 }
        if w.starts_with(q1) { return 3.0 }
        let mut best = 0.0;
        for (i, _) in w.match_indices(q1) {
            if w.as_bytes()[i - 1] == b' ' { return 2.0 }
            best = 1.0;
        }
        // "jayz" is Jay-Z.
        if self.joined.starts_with(&q.joined) { 2.5 } else { best }
    }

    fn has_word(&self, start: &str) -> bool { self.words.split(' ').any(|w| w.starts_with(start)) }
}

pub(crate) fn plain(s: &str) -> String {
    let c: Vec<char> = s.to_lowercase().chars().collect();
    let mut out = String::with_capacity(s.len());
    for (i, &x) in c.iter().enumerate() {
        let inside = i > 0 && c[i - 1].is_alphanumeric() && c.get(i + 1).is_some_and(|n| n.is_alphanumeric());
        match x {
            '$' => out.push('s'),
            '!' if inside => out.push('i'),
            'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' | 'ā' | 'ă' | 'ą' => out.push('a'),
            'ç' | 'ć' | 'č' => out.push('c'),
            'ď' | 'đ' | 'ð' => out.push('d'),
            'è' | 'é' | 'ê' | 'ë' | 'ē' | 'ė' | 'ę' | 'ě' => out.push('e'),
            'ğ' | 'ģ' => out.push('g'),
            'ì' | 'í' | 'î' | 'ï' | 'ī' | 'į' | 'ı' => out.push('i'),
            'ł' | 'ľ' | 'ļ' => out.push('l'),
            'ñ' | 'ń' | 'ň' | 'ņ' => out.push('n'),
            'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' | 'ō' | 'ő' => out.push('o'),
            'ř' | 'ŕ' => out.push('r'),
            'ś' | 'š' | 'ş' | 'ș' => out.push('s'),
            'ť' | 'ţ' | 'ț' => out.push('t'),
            'ù' | 'ú' | 'û' | 'ü' | 'ū' | 'ů' | 'ű' | 'ų' => out.push('u'),
            'ý' | 'ÿ' => out.push('y'),
            'ź' | 'ż' | 'ž' => out.push('z'),
            'æ' => out.push_str("ae"),
            'œ' => out.push_str("oe"),
            'ß' => out.push_str("ss"),
            // An accent sent as its own character, and marks people leave out.
            '\u{300}'..='\u{36f}' | '\'' | '’' | '‘' | '.' | ',' => {}
            _ if x.is_alphanumeric() => out.push(x),
            _ => if !out.is_empty() && !out.ends_with(' ') { out.push(' ') },
        }
    }
    let t = out.trim_end();
    // A name with no letters in it, such as "@", stays as it is.
    if t.is_empty() { s.trim().to_lowercase() } else { t.into() }
}

#[derive(Default)]
pub struct Index(Vec<Row>);

impl Index {
    pub(crate) fn new(l: &Library) -> Self {
        let none = || Name { words: String::new(), joined: String::new() };
        let mut rows = Vec::new();
        let mut artists: Vec<(&str, Vec<&Album>)> = Vec::new();
        let mut at = std::collections::HashMap::new();
        for a in &l.albums {
            let i = *at.entry(a.artist.as_str()).or_insert_with(|| { artists.push((&a.artist, Vec::new())); artists.len() - 1 });
            artists[i].1.push(a);
        }
        for (name, list) in artists {
            let cover = list.iter().find(|a| a.thumb.is_some()).unwrap_or(&list[0]);
            rows.push(Row { name: Name::new(name), artist: none(), boost: 0.8 + (list.len() as f32 / 200.0).min(0.15), hit: Hit { kind: Kind::Artist, id: name.into(), title: name.into(), album: cover.id.clone(), n: list.len() } });
        }
        rows.extend(l.playlists.iter().filter(|p| !p.tracks.is_empty()).map(Self::row));
        for c in l.collections.iter().filter(|c| !c.albums.is_empty()) {
            rows.push(Row { name: Name::new(&c.title), artist: none(), boost: 0.6, hit: Hit { kind: Kind::Collection, id: c.id.clone(), title: c.title.clone(), album: c.albums[0].clone(), n: c.albums.len() } });
        }
        for a in &l.albums {
            let played = if a.played.is_some() { 0.05 } else { 0.0 };
            rows.push(Row { name: Name::new(&a.title), artist: Name::new(&a.artist), boost: 0.5 + played, hit: Hit { kind: Kind::Record, id: a.id.clone(), title: a.title.clone(), album: a.id.clone(), n: 0 } });
            for (i, t) in l.tracks.get(&a.id).into_iter().flatten().enumerate() {
                let t: &Track = t;
                rows.push(Row { name: Name::new(&t.title), artist: Name::new(t.artist.as_ref().unwrap_or(&a.artist)), boost: if t.played.is_some() { 0.05 } else { 0.0 }, hit: Hit { kind: Kind::Song, id: t.id.clone(), title: t.title.clone(), album: a.id.clone(), n: i } });
            }
        }
        Index(rows)
    }

    fn row(p: &Playlist) -> Row {
        Row { name: Name::new(&p.title), artist: Name { words: String::new(), joined: String::new() }, boost: 0.6, hit: Hit { kind: Kind::Playlist, id: p.id.clone(), title: p.title.clone(), album: p.tracks[0].album.clone(), n: p.tracks.len() } }
    }

    /// Changes one playlist, or takes it away.
    pub(crate) fn playlist(&mut self, id: &str, p: Option<&Playlist>) {
        self.0.retain(|r| r.hit.kind != Kind::Playlist || r.hit.id != id);
        self.0.extend(p.filter(|p| !p.tracks.is_empty()).map(Self::row));
    }

    pub fn find(&self, text: &str, limit: usize) -> Vec<&Hit> {
        let q = Name::new(text);
        if q.words.is_empty() { return Vec::new() }
        let words: Vec<&str> = q.words.split(' ').collect();
        let mut l: Vec<(f32, &Hit)> = self.0.iter().filter_map(|r| {
            let mut s = r.name.score(&q);
            // An artist's name also finds their records, below the artist.
            if r.hit.kind == Kind::Record { s = s.max(r.artist.score(&q) - 1.2) }
            // "kendrick humble" finds a song by its artist and title together.
            if s <= 0.0 && words.len() > 1 && words.iter().any(|w| r.name.has_word(w)) && words.iter().all(|w| r.name.has_word(w) || r.artist.has_word(w)) { s = 1.5 }
            (s > 0.0).then_some((s + r.boost, &r.hit))
        }).collect();
        l.sort_by(|a, b| b.0.total_cmp(&a.0));
        l.truncate(limit);
        l.into_iter().map(|x| x.1).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn index(rows: &[(&str, &str, &[&str])]) -> Index {
        let mut l = Library::default();
        for (artist, title, songs) in rows {
            let t = |(i, s): (usize, &&str)| Track { plays: 0, kbps: None, bytes: None, id: format!("{title}{i}"), album: title.to_string(), title: s.to_string(), artist: None, disc: 1, number: i as i64, ms: 0, part: "/p".into(), played: None };
            l.tracks.insert(title.to_string(), songs.iter().enumerate().map(t).collect());
            l.albums.push(Album { id: title.to_string(), title: title.to_string(), artist: artist.to_string(), year: None, added: 0, played: None, thumb: None, letter: String::new(), genres: vec![], lossless: false });
        }
        Index::new(&l)
    }
    fn first(i: &Index, q: &str) -> (Kind, String) { i.find(q, 6).first().map(|h| (h.kind, h.title.clone())).unwrap_or((Kind::Song, "nothing".into())) }

    #[test]
    fn names_are_found_however_you_type_them() {
        let i = index(&[("A$AP Rocky", "Testing", &[]), ("Beyoncé", "Lemonade", &[]), ("JAY-Z", "The Blueprint", &[]), ("M.I.A.", "Kala", &[]), ("@", "Autosmile", &[])]);
        for (q, name) in [("asap", "A$AP Rocky"), ("beyonce", "Beyoncé"), ("BEYONCÉ", "Beyoncé"), ("jayz", "JAY-Z"), ("jay z", "JAY-Z"), ("mia", "M.I.A."), ("@", "@")] {
            assert_eq!(first(&i, q), (Kind::Artist, name.into()), "{q}");
        }
    }

    #[test]
    fn the_closest_name_comes_first() {
        let i = index(&[("Someone", "Blueberry", &["Blue"]), ("Other", "Out of the Blue", &[]), ("Joni Mitchell", "Blue", &["Carey"])]);
        let l: Vec<_> = i.find("blue", 6).into_iter().map(|h| (h.kind, h.title.as_str())).collect();
        assert_eq!(l, [(Kind::Record, "Blue"), (Kind::Song, "Blue"), (Kind::Record, "Blueberry"), (Kind::Record, "Out of the Blue")]);
    }

    #[test]
    fn an_artist_comes_with_their_records_and_a_song_can_be_named_with_its_artist() {
        let i = index(&[("Kendrick Lamar", "DAMN.", &["DNA.", "HUMBLE."]), ("Other", "Humble Pie", &[])]);
        let l: Vec<_> = i.find("kendrick", 6).into_iter().map(|h| h.kind).collect();
        assert_eq!(l, [Kind::Artist, Kind::Record]);
        let h = i.find("kendrick humble", 6);
        assert_eq!((h.len(), h[0].kind, h[0].n), (1, Kind::Song, 1));
        assert!(i.find("  ", 6).is_empty() && i.find("zzz", 6).is_empty());
    }
}
