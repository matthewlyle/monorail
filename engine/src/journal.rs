//! What playback was like on this device, for finding out later why music went silent away from home.
//! It never leaves the device unless someone shares it, so it holds nothing about the server, the account or what was played.
use serde::{Deserialize, Serialize};
use std::{fmt::Write as _, fs, io::Write as _, path::PathBuf, sync::Mutex};

const MOST: u64 = 600_000;
const KEEP: usize = 300_000;
/// What a share sheet can carry on Android is limited.
const LINES: usize = 1500;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Entry {
    /// Milliseconds since 1970. The app says, because calls don't arrive in order.
    at: u64,
    #[serde(flatten)]
    what: What,
    #[serde(default)]
    net: String,
    /// Where the song comes from: `here`, `whole` or `smaller`.
    #[serde(default)]
    kind: String,
    /// The app isn't on screen.
    #[serde(default)]
    away: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "what", rename_all = "snake_case")]
pub enum What {
    /// A song began, this long after it was asked for.
    Began { after: f64 },
    /// Still no sound after a second. `why` is `start`, `jump` or `dry`.
    Quiet { why: String, second: f64 },
    /// How a silence ended, and how long it was: `back`, `next` for another song by itself, `paused` by itself, or `left` when someone did something.
    Heard { why: String, second: f64, after: f64, end: String },
    /// Something other than Monorail and the person paused it.
    Taken,
    /// The player gave up on a song, with the system's own number for why.
    Failed { code: i64 },
    /// The connection is another one now, which is `net`.
    Moved,
    /// How smooth a movement was.
    Frames { name: String, count: u32, late: u32, longest: u32 },
}

pub struct Journal(Mutex<PathBuf>);

impl Journal {
    pub fn new(p: PathBuf) -> Self {
        if fs::metadata(&p).is_ok_and(|m| m.len() > MOST) && let Ok(s) = fs::read_to_string(&p) {
            let from = s.len() - KEEP;
            let cut = s.bytes().skip(from).position(|b| b == b'\n').map_or(s.len(), |i| from + i + 1);
            let _ = crate::write(&p, &s.as_bytes()[cut..]);
        }
        Journal(Mutex::new(p))
    }

    pub fn add(&self, e: &Entry) {
        let p = self.0.lock().unwrap();
        let Ok(mut line) = serde_json::to_vec(e) else { return };
        line.push(b'\n');
        let _ = fs::OpenOptions::new().create(true).append(true).open(&*p).and_then(|mut f| f.write_all(&line));
    }

    pub fn clear(&self) { let _ = fs::remove_file(&*self.0.lock().unwrap()); }

    /// `zone` is how many seconds the clock here is ahead of Greenwich.
    pub fn text(&self, about: &str, zone: i64) -> String {
        let s = fs::read_to_string(&*self.0.lock().unwrap()).unwrap_or_default();
        // Half a line is left when the app ends in the middle of one.
        let mut l: Vec<Entry> = s.lines().filter_map(|l| serde_json::from_str(l).ok()).collect();
        l.sort_by_key(|e| e.at);
        tell(&l, about, zone)
    }
}

fn date(at: u64, zone: i64) -> (String, String) {
    let s = at as i64 / 1000 + zone;
    let (days, t) = (s.div_euclid(86400), s.rem_euclid(86400));
    // From http://howardhinnant.github.io/date_algorithms.html#civil_from_days
    let z = days + 719_468;
    let (era, doe) = (z.div_euclid(146_097), z.rem_euclid(146_097));
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    let y = yoe + era * 400 + i64::from(m <= 2);
    let month = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][m as usize - 1];
    (format!("{d} {month} {y}"), format!("{:02}:{:02}:{:02}", t / 3600, t / 60 % 60, t % 60))
}

fn long(s: f64) -> String { if s < 9.95 { format!("{s:.1} s") } else if s < 120.0 { format!("{s:.0} s") } else { format!("{:.0} min", s / 60.0) } }
fn place(s: f64) -> String { format!("{}:{:02}", s as u64 / 60, s as u64 % 60) }

fn tell(l: &[Entry], about: &str, zone: i64) -> String {
    let mut out = format!("Monorail playback log\n{about}\n");
    let Some(first) = l.first() else { return out + "\nNothing has played yet.\n" };
    let _ = writeln!(out, "Since {}\n", date(first.at, zone).0);
    let mut starts: Vec<f64> = l.iter().filter_map(|e| if let What::Began { after } = e.what { Some(after) } else { None }).collect();
    starts.sort_by(f64::total_cmp);
    if let Some(most) = starts.last() {
        let _ = writeln!(out, "Songs started: {}. Half within {}, the slowest in {}.", starts.len(), long(starts[starts.len() / 2]), long(*most));
    }
    let gaps: Vec<f64> = l.iter().filter_map(|e| match &e.what { What::Heard { why, after, .. } if why == "dry" => Some(*after), _ => None }).collect();
    let _ = if gaps.is_empty() { writeln!(out, "The sound never ran out in the middle of a song.") } else {
        writeln!(out, "Times the sound ran out: {}. That's {} in all, and the longest was {}.", gaps.len(), long(gaps.iter().sum()), long(gaps.iter().copied().fold(0.0, f64::max)))
    };
    let mut day = String::new();
    for e in &l[l.len().saturating_sub(LINES)..] {
        let (d, t) = date(e.at, zone);
        if d != day { let _ = writeln!(out, "\n{d}"); day = d }
        let _ = write!(out, "{t}  ");
        let _ = match &e.what {
            What::Began { after } => write!(out, "Song started after {}", long(*after)),
            What::Quiet { why, second } => write!(out, "{} {}", match why.as_str() { "start" => "Still waiting to start at", "jump" => "Still waiting after a jump to", _ => "Sound ran out at" }, place(*second)),
            What::Heard { second, after, end, .. } => write!(out, "{} {} of silence at {}", match end.as_str() { "back" => "Sound back after", "next" => "Went to a downloaded song after", "paused" => "Paused itself after", _ => "Someone changed something after" }, long(*after), place(*second)),
            What::Taken => write!(out, "Paused by something other than Monorail"),
            What::Failed { code } => write!(out, "The player gave up on a song ({code})"),
            What::Moved => write!(out, "Now on {}", net(&e.net)),
            What::Frames { name, count, late, longest } => write!(out, "Movement, {name}: {late} of {count} frames late, longest {longest} ms"),
        };
        if !matches!(e.what, What::Moved | What::Frames { .. }) {
            let kind = match e.kind.as_str() { "here" => "Downloaded", "smaller" => "Smaller version", _ => "Original file" };
            let _ = write!(out, ". {kind}, {}{}", net(&e.net), if e.away { ", app not on screen" } else { "" });
        }
        out.push('\n');
    }
    out
}

fn net(s: &str) -> &str { match s { "wifi" => "Wi-Fi", "mobile" => "mobile data", _ => "no connection" } }

#[cfg(test)]
mod tests {
    use super::*;

    fn at(at: u64, what: What, net: &str, kind: &str) -> Entry { Entry { at, what, net: net.into(), kind: kind.into(), away: at % 2 == 1 } }

    #[test]
    fn it_says_what_happened_in_order() {
        let p = std::env::temp_dir().join(format!("monorail-journal-{}", std::process::id()));
        let j = Journal::new(p.clone());
        // 27 December 2026, 14:03:12 in New York.
        let t = 1_798_398_192_000;
        j.add(&at(t + 60_001, What::Heard { why: "dry".into(), second: 148.0, after: 6.24, end: "back".into() }, "mobile", "smaller"));
        j.add(&at(t, What::Began { after: 0.34 }, "wifi", "whole"));
        j.add(&at(t + 50_000, What::Moved, "mobile", ""));
        fs::OpenOptions::new().append(true).open(&p).unwrap().write_all(b"{\"at\":17").unwrap();
        assert_eq!(j.text("iPhone", -5 * 3600), "Monorail playback log\niPhone\nSince 27 December 2026\n
Songs started: 1. Half within 0.3 s, the slowest in 0.3 s.
Times the sound ran out: 1. That's 6.2 s in all, and the longest was 6.2 s.

27 December 2026
14:03:12  Song started after 0.3 s. Original file, Wi-Fi
14:04:02  Now on mobile data
14:04:12  Sound back after 6.2 s of silence at 2:28. Smaller version, mobile data, app not on screen
");
        j.clear();
        assert!(j.text("iPhone", 0).contains("Nothing has played yet"));
    }

    #[test]
    fn a_long_one_loses_its_oldest_lines() {
        let p = std::env::temp_dir().join(format!("monorail-journal-long-{}", std::process::id()));
        let j = Journal::new(p.clone());
        let e = at(5, What::Failed { code: 1 }, "wifi", "whole");
        let n = MOST as usize / serde_json::to_vec(&e).unwrap().len() + 10;
        fs::write(&p, (0..n as u64).map(|i| serde_json::to_string(&at(i, What::Failed { code: 1 }, "wifi", "whole")).unwrap() + "\n").collect::<String>()).unwrap();
        drop(j);
        let _ = Journal::new(p.clone());
        let s = fs::read_to_string(&p).unwrap();
        assert!(s.len() <= KEEP && s.starts_with('{') && s.trim_end().ends_with('}'));
        assert_eq!(serde_json::from_str::<Entry>(s.lines().last().unwrap()).unwrap().at, n as u64 - 1);
        fs::remove_file(&p).unwrap();
    }
}
