//! Who goes first when the connection can't carry everything. The song that's playing does: covers and downloads wait while it has little in hand.
use std::{sync::{Condvar, Mutex}, time::{Duration, Instant}};

/// The start of a song is always low for a moment, and on a good connection nothing should wait for that.
const PATIENCE: Duration = Duration::from_secs(2);
/// An app that has said nothing for this long isn't playing any more.
const STALE: Duration = Duration::from_secs(5);
/// A cover someone is looking at doesn't wait for ever. After this it goes, one at a time.
const MOST: Duration = Duration::from_secs(8);

#[derive(Default)]
struct Hand { said: Option<Instant>, low: Option<Instant>, short: bool, scant: bool }

#[derive(Default)]
pub struct Line { hand: Mutex<Hand>, turn: Condvar, one: Mutex<()> }

impl Line {
    /// The app says once a second how many seconds of the playing song are here. The answer is whether downloads should wait.
    pub fn say(&self, ahead: f64, whole: bool) -> bool { self.say_at(ahead, whole, Instant::now()) }

    fn say_at(&self, ahead: f64, whole: bool, now: Instant) -> bool {
        let mut h = self.hand.lock().unwrap();
        h.said = Some(now);
        h.low = if whole || ahead >= 10.0 { None } else { h.low.or(Some(now)) };
        let low = h.low.is_some_and(|t| now - t >= PATIENCE);
        h.short = !whole && (low || h.short && ahead < 20.0);
        h.scant = !whole && (low && ahead < 6.0 || h.scant && ahead < 12.0);
        self.turn.notify_all();
        h.short
    }

    fn wait(&self, most: Duration, held: fn(&Hand) -> bool) -> bool {
        let end = Instant::now() + most;
        let mut h = self.hand.lock().unwrap();
        let mut waited = false;
        while held(&h) && h.said.is_some_and(|t| t.elapsed() < STALE) && Instant::now() < end {
            waited = true;
            h = self.turn.wait_timeout(h, Duration::from_millis(500)).unwrap().0;
        }
        waited
    }

    /// Before fetching something that's on screen, or soon will be.
    pub fn seen<T>(&self, get: impl FnOnce() -> T) -> T {
        // One at a time until there's plenty, or all that were waiting would come at once.
        if !self.hand.lock().unwrap().short { return get() }
        let _one = self.one.lock().unwrap();
        self.wait(MOST, |h| h.scant);
        get()
    }

    /// Before fetching something nobody is looking at.
    pub fn unseen(&self) { self.wait(Duration::from_secs(3600), |h| h.short); }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn downloads_wait_while_the_song_has_little_in_hand() {
        let (l, t) = (Line::default(), Instant::now());
        let say = |ahead, whole, s| l.say_at(ahead, whole, t + Duration::from_secs(s));
        assert!(!say(0.0, false, 0), "a song that has only just begun");
        assert!(!say(3.0, false, 1));
        assert!(say(4.0, false, 2));
        assert!(say(15.0, false, 3), "not until there's plenty");
        assert!(!say(20.0, false, 4));
        assert!(!say(15.0, false, 5), "and then not until it's low again");
        assert!(!say(9.0, false, 6) && say(8.0, false, 8));
        assert!(!say(3.0, true, 9), "all of it is here");
    }

    #[test]
    fn a_cover_waits_for_the_song_but_not_for_a_player_that_stopped() {
        let l = Line::default();
        let ago = Instant::now() - Duration::from_secs(4);
        l.say_at(1.0, false, ago - Duration::from_secs(3));
        l.say_at(1.0, false, ago);
        let begun = Instant::now();
        l.seen(|| ());
        let took = begun.elapsed();
        assert!(took >= Duration::from_millis(900) && took < Duration::from_secs(3), "{took:?}");
    }
}
