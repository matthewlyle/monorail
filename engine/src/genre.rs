//! Plex has dozens of genre names, many with one or two records. Each is filed under one of a few that are worth choosing from.

pub fn file(name: &str) -> Option<&'static str> {
    let n = name.to_lowercase();
    let has = |l: &[&str]| l.iter().any(|w| n.contains(w));
    let word = |w: &str| n.split(|c: char| !c.is_alphanumeric()).any(|x| x == w);
    Some(match () {
        _ if word("emo") => "Emo",
        _ if has(&["punk"]) || (has(&["hardcore"]) && !has(&["hip hop", "hip-hop"])) => "Punk",
        _ if has(&["r&b"]) || word("soul") => "R&B",
        _ if has(&["hip hop", "hip-hop", "boom bap", "dirty south", "nerdcore", "hip house"]) || word("rap") || word("trap") => "Hip Hop",
        _ if has(&["electro", "house", "techno", "club", "glitch", "industrial", "synth"]) => "Electronic",
        _ if has(&["country", "americana"]) => "Country",
        _ if has(&["folk"]) => "Folk",
        _ if has(&["metal"]) => "Metal",
        _ if has(&["jazz", "blues"]) => "Jazz",
        _ if has(&["soundtrack"]) => "Soundtrack",
        _ if has(&["classical"]) => "Classical",
        _ if has(&["reggae", "dancehall"]) => "Reggae",
        _ if has(&["pop"]) => "Pop",
        _ if has(&["rock", "indie", "alternative"]) => "Rock",
        _ => return None,
    })
}

/// Every genre a record is filed under, once each, in Plex's order.
pub fn all<'a>(names: impl Iterator<Item = &'a str>) -> Vec<String> {
    let mut l: Vec<String> = Vec::new();
    for g in names.filter_map(file) {
        if !l.iter().any(|x| x == g) { l.push(g.into()) }
    }
    l
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn small_genres_join_the_large_ones() {
        for (name, to) in [("Indie Rock", "Rock"), ("Hip-Hop/Rap", "Hip Hop"), ("Trap", "Hip Hop"), ("Contemporary R&B", "R&B"), ("Hip Hop Soul", "R&B"), ("Hardcore Hip Hop", "Hip Hop"), ("Hardcore Punk", "Punk"), ("Midwest Emo", "Emo"), ("Indie Pop", "Pop"), ("Synth-Pop", "Electronic"), ("Soundtrack", "Soundtrack"), ("Indie Folk", "Folk")] {
            assert_eq!(file(name), Some(to), "{name}");
        }
        assert_eq!(file("Miscellaneous"), None);
    }

    #[test]
    fn a_record_is_filed_once_under_each() {
        assert_eq!(all(["Rock", "Indie Rock", "Pop", "Music"].into_iter()), ["Rock", "Pop"]);
    }
}
