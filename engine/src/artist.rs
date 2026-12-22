//! What an artist's page says and shows. Plex has the bio, similar artists and pictures. TheAudioDB has the logo.
use crate::plex::Result;
use image::{ImageFormat, RgbaImage};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::io::Cursor;

pub const VERSION: u32 = 1;
/// How long what was found stays good: 60 days.
pub const KEEPS: u64 = 60 * 86400;

/// An artist in the library, as the server lists them.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Person {
    pub id: String,
    pub name: String,
    pub photo: Option<String>,
    pub art: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Facts {
    pub version: u32,
    /// When it was found. 0 when TheAudioDB couldn't be reached, so it's tried again.
    pub at: u64,
    pub bio: String,
    pub kind: String,
    pub from: String,
    pub similar: Vec<String>,
    /// File names. The folder can move.
    pub logo: Option<String>,
    pub back: Option<String>,
}

fn tags(v: &Value, k: &str) -> Vec<String> {
    v[k].as_array().into_iter().flatten().filter_map(|t| t["tag"].as_str()).map(Into::into).collect()
}

impl Facts {
    /// From the server's own page about the artist, and TheAudioDB's when it has one.
    pub fn new(plex: &Value, db: &Value) -> Self {
        let text = |v: &Value| v.as_str().unwrap_or("").trim().to_owned();
        let mut kind = text(&db["strGenre"]);
        if kind.is_empty() {
            let vague = ["Pop/Rock", "Alternative/Indie Rock"];
            kind = tags(plex, "Style").into_iter().find(|s| !vague.contains(&s.as_str())).or_else(|| tags(plex, "Genre").into_iter().next()).unwrap_or_default().replace(" (Rap)", "");
        }
        let from = text(&db["strCountry"]);
        let from = [", USA", ", UK"].iter().find_map(|end| from.strip_suffix(end)).unwrap_or(&from).to_owned();
        Facts { version: VERSION, bio: text(&plex["summary"]), kind, from, similar: tags(plex, "Similar"), ..Default::default() }
    }
}

/// The artist's MusicBrainz ID, which TheAudioDB knows them by.
pub fn brainz(plex: &Value) -> Option<&str> {
    plex["Guid"].as_array()?.iter().filter_map(|g| g["id"].as_str()?.strip_prefix("mbid://"))
        .find(|i| i.len() == 36 && i.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-'))
}

/// Cuts the empty edges off a logo. A dark one is made white, because pages are black.
pub fn logo(png: &[u8]) -> Result<Vec<u8>> {
    let mut i = image::load_from_memory(png).map_err(|e| e.to_string())?.into_rgba8();
    let (mut x0, mut y0, mut x1, mut y1, mut sum, mut all) = (u32::MAX, u32::MAX, 0, 0, [0f64; 3], 0f64);
    for (x, y, p) in i.enumerate_pixels() {
        if p[3] > 16 { (x0, y0, x1, y1) = (x0.min(x), y0.min(y), x1.max(x), y1.max(y)) }
        for c in 0..3 { sum[c] += p[c] as f64 * p[3] as f64 }
        all += p[3] as f64;
    }
    if x0 > x1 || x1 - x0 < 16 || y1 - y0 < 8 { return Err("empty logo".into()) }
    // A picture with no see-through part would sit on the page as a box.
    if all > 0.97 * 255.0 * i.width() as f64 * i.height() as f64 { return Err("not a logo".into()) }
    if sum.iter().all(|s| s / all < 0.45 * 255.0) { for p in i.pixels_mut() { (p[0], p[1], p[2]) = (255, 255, 255) } }
    let cut: RgbaImage = image::imageops::crop_imm(&i, x0, y0, x1 - x0 + 1, y1 - y0 + 1).to_image();
    let mut out = Cursor::new(Vec::new());
    cut.write_to(&mut out, ImageFormat::Png).map_err(|e| e.to_string())?;
    Ok(out.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;
    use serde_json::json;

    fn png(c: [u8; 3], inside: bool) -> Vec<u8> {
        let i = RgbaImage::from_fn(100, 60, |x, y| Rgba([c[0], c[1], c[2], if !inside || (20..70).contains(&x) && (10..40).contains(&y) { 255 } else { 0 }]));
        let mut o = Cursor::new(Vec::new());
        i.write_to(&mut o, ImageFormat::Png).unwrap();
        o.into_inner()
    }

    #[test]
    fn a_logo_loses_its_edges_and_a_dark_one_turns_white() {
        let look = |c| image::load_from_memory(&logo(&png(c, true)).unwrap()).unwrap().into_rgba8();
        assert_eq!(look([230, 30, 30]).dimensions(), (50, 30));
        assert_eq!(look([230, 30, 30]).get_pixel(5, 5).0, [230, 30, 30, 255]);
        assert_eq!(look([20, 10, 40]).get_pixel(5, 5).0, [255, 255, 255, 255]);
        assert!(logo(&png([255; 3], false)).is_err());
    }

    #[test]
    fn facts_come_from_both() {
        let p = json!({ "summary": " A band. ", "Style": [{ "tag": "Pop/Rock" }, { "tag": "Trap (Rap)" }], "Similar": [{ "tag": "B" }], "Guid": [{ "id": "mbid://d700b3f5-45af-4d02-95ed-57d301bda93e" }] });
        let f = Facts::new(&p, &Value::Null);
        assert_eq!((f.bio.as_str(), f.kind.as_str(), f.from.as_str()), ("A band.", "Trap", ""));
        let f = Facts::new(&p, &json!({ "strGenre": "Post-Rock", "strCountry": "Austin, Texas, USA" }));
        assert_eq!((f.kind.as_str(), f.from.as_str()), ("Post-Rock", "Austin, Texas"));
        assert_eq!(brainz(&p), Some("d700b3f5-45af-4d02-95ed-57d301bda93e"));
        assert_eq!(brainz(&json!({ "Guid": [{ "id": "mbid://../../x" }] })), None);
    }
}
