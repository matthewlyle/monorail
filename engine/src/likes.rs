//! Songs you like. On the server, that's five stars, so every device has the same ones.
use crate::{Library, Playlist, search};
use serde::{Deserialize, Serialize};
use std::cmp::Reverse;

/// Liked Songs is a playlist like any other to everything else here.
pub(crate) const ID: &str = "liked";
/// Five stars. The server counts in halves.
pub(crate) const STARS: f64 = 10.0;

/// A song you liked, or don't any more.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct Like {
    pub server: String,
    pub track: String,
    pub on: bool,
    pub at: u64,
    /// The server has it. It's kept until the library has been read again, because one that's on its way may be from before.
    pub sent: bool,
}

/// Puts what was liked here over what the server said.
pub(crate) fn over(l: &mut Library, likes: &[Like]) {
    for x in likes.iter().filter(|x| x.server == l.server) {
        if x.on { l.liked.insert(x.track.clone(), x.at); } else { l.liked.remove(&x.track); }
    }
    gather(l);
}

/// Makes Liked Songs from the songs that are, newest first. It's only there when there are some.
pub(crate) fn gather(l: &mut Library) {
    l.playlists.retain(|p| p.id != ID);
    let mut tracks: Vec<_> = l.albums.iter().flat_map(|a| l.tracks.get(&a.id).into_iter().flatten().map(move |t| (a, t)))
        .filter_map(|(a, t)| {
            let at = *l.liked.get(&t.id)?;
            let mut t = t.clone();
            t.artist.get_or_insert_with(|| a.artist.clone());
            Some((at, t))
        }).collect();
    if tracks.is_empty() { return }
    tracks.sort_by_key(|t| Reverse(t.0));
    let p = Playlist { id: ID.into(), title: "Liked Songs".into(), played: None, added: tracks[0].0, tracks: tracks.into_iter().map(|t| t.1).collect() };
    l.playlists.insert(0, p);
}

/// One more or one fewer, without going through the rest of the library's names again.
pub(crate) fn index(i: &mut search::Index, l: &Library) { i.playlist(ID, l.playlists.iter().find(|p| p.id == ID)) }

#[cfg(test)]
mod tests {
    use crate::App;
    use serde_json::{Value, json};
    use std::fs;

    /// A saved library with one album of three songs. The middle one already has five stars.
    fn open(name: &str) -> (App, std::path::PathBuf) {
        let dir = std::env::temp_dir().join(format!("tinytunes-likes-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let t = |i: u32| json!({ "id": i.to_string(), "album": "7", "title": format!("Song {i}"), "artist": null, "disc": 1, "number": i, "ms": 1000, "part": "/p" });
        let l = json!({ "server": "home", "albums": [{ "id": "7", "title": "Album", "artist": "Someone", "year": 2000, "added": 1, "played": null, "thumb": null }], "tracks": { "7": [t(1), t(2), t(3)] }, "liked": { "2": 50 } });
        fs::write(dir.join("library.json"), l.to_string()).unwrap();
        let a = App::open(&dir, "test");
        // Nothing answers here, so likes wait.
        ask(&a, json!({ "op": "use_server", "server": { "id": "home", "name": "", "url": "http://127.0.0.1:1", "token": "t", "section": "5" } }));
        (a, dir)
    }
    fn ask(a: &App, q: Value) -> Value { serde_json::from_str::<Value>(&a.call(&q.to_string())).unwrap()["ok"].take() }
    fn like(a: &App, t: &str, on: bool) -> Value { ask(a, json!({ "op": "like", "track": t, "on": on })) }
    fn songs(a: &App) -> String { ask(a, json!({ "op": "playlist_tracks", "id": "liked" })).as_array().unwrap().iter().map(|t| t["id"].as_str().unwrap()).collect::<Vec<_>>().join(" ") }

    #[test]
    fn a_liked_song_goes_first_and_is_still_there_without_the_server() {
        let (a, dir) = open("first");
        let r = like(&a, "3", true);
        assert_eq!((&r["playlist"]["count"], r["at"].is_u64()), (&json!(2), true));
        assert_eq!(songs(&a), "3 2");
        ask(&a, json!({ "op": "send_likes" }));
        let again = App::open(&dir, "test");
        assert_eq!(songs(&again), "3 2");
        assert_eq!(ask(&again, json!({ "op": "library" }))["liked"]["2"], json!(50));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn the_list_goes_with_its_last_song_and_search_follows() {
        let (a, dir) = open("last");
        let found = |a: &App| ask(a, json!({ "op": "search", "text": "liked songs", "limit": 5 })).as_array().unwrap().len();
        like(&a, "2", false);
        assert_eq!((songs(&a).as_str(), found(&a)), ("", 0));
        assert!(ask(&a, json!({ "op": "library" }))["playlists"].as_array().unwrap().is_empty());
        like(&a, "1", true);
        assert_eq!((songs(&a).as_str(), found(&a)), ("1", 1));
        assert_eq!(ask(&a, json!({ "op": "playlist_tracks", "id": "liked" }))[0]["artist"], json!("Someone"));
        let _ = fs::remove_dir_all(&dir);
    }
}
