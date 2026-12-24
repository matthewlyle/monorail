use crate::{Album, Library, Track};
use std::collections::HashMap;

/// A date in words. Plex says the first of January when it only knows the year, so that isn't one.
pub(crate) fn day(date: &str) -> Option<String> {
    let mut n = date.get(..10)?.split('-').map(|p| p.parse::<usize>().ok());
    let (y, m, d) = (n.next()??, n.next()??, n.next()??);
    if (m, d) == (1, 1) { return None }
    let month = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"].get(m.checked_sub(1)?)?;
    Some(format!("{month} {d}, {y}"))
}

/// An artist's songs that most people listen to, or none when they'd mostly repeat the only album there is.
pub(crate) fn popular<'a>(l: &'a Library, name: &str) -> Vec<&'a Track> {
    let albums: Vec<&Album> = l.albums.iter().filter(|a| a.artist == name).collect();
    if albums.len() < 2 { return vec![] }
    let own = name.to_lowercase();
    let theirs = |t: &Track| t.artist.as_ref().is_none_or(|a| a.to_lowercase().contains(&own));
    // The same song can be on a single, an album and a compilation. Albums come oldest first.
    let mut best: HashMap<String, (&Track, bool, u64)> = HashMap::new();
    for a in albums {
        let songs = l.tracks.get(&a.id).map_or(&[][..], |s| s);
        let long = songs.len() >= 7;
        for t in songs.iter().filter(|t| t.fans > 0 && theirs(t)) {
            let b = best.entry(t.title.to_lowercase()).or_insert((t, long, 0));
            if long && !b.1 { (b.0, b.1) = (t, true) }
            b.2 = b.2.max(t.fans);
        }
    }
    let mut top: Vec<_> = best.into_values().collect();
    top.sort_by(|a, b| (b.2, &a.0.title, &a.0.id).cmp(&(a.2, &b.0.title, &b.0.id)));
    top.truncate(6);
    if top.len() < 3 { return vec![] }
    top.into_iter().map(|t| t.0).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn a_day_is_only_said_when_plex_knows_it() {
        assert_eq!(day("2024-06-07").as_deref(), Some("June 7, 2024"));
        for unknown in ["2006-01-01", "2006", "soon", "2024-13-07"] { assert_eq!(day(unknown), None) }
    }

    #[test]
    fn popular_songs_come_once_from_the_first_whole_album() {
        let mut l = Library::default();
        let add = |l: &mut Library, id: &str, songs: &[(&str, u64, Option<&str>)]| {
            l.albums.push(serde_json::from_value(json!({ "id": id, "title": id, "artist": "Wayne", "year": null, "added": 0, "played": null, "thumb": null })).unwrap());
            l.tracks.insert(id.into(), songs.iter().enumerate().map(|(i, (title, fans, artist))| serde_json::from_value(json!({ "id": format!("{id}{i}"), "album": id, "title": title, "artist": artist, "disc": 1, "number": i, "ms": 1, "part": "/p", "fans": fans })).unwrap()).collect());
        };
        let whole = [("hit", 7, None), ("B", 5, None), ("C", 4, Some("Wayne feat. Someone")), ("D", 0, None), ("E", 9, Some("Someone else")), ("F", 1, None), ("G", 1, None)];
        add(&mut l, "album", &whole);
        assert!(popular(&l, "Wayne").is_empty());
        l = Library::default();
        add(&mut l, "single", &[("Hit", 8, None)]);
        add(&mut l, "album", &whole);
        add(&mut l, "best of", &whole);
        let top: Vec<_> = popular(&l, "Wayne").iter().map(|t| t.id.as_str()).collect();
        assert_eq!(top, ["album0", "album1", "album2", "album5", "album6"]);
    }
}
