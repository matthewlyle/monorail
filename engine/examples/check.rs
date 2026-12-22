//! Runs the engine against a server and times it: check <server url> <token> <dir>
use std::time::Instant;
fn main() {
    let a: Vec<String> = std::env::args().collect();
    let e = tinytunes::Engine::open(a[3].as_ref(), "engine-check");
    if a[1] == "pin" {
        let v: serde_json::Value = serde_json::from_str(&e.call(r#"{"op":"pin"}"#)).unwrap();
        let u = v["ok"]["url"].as_str().unwrap_or("none").split('?').next().unwrap().to_owned();
        println!("pin: error {:?}, page {u}", v["error"]);
        println!("not signed in yet: {}", e.call(&serde_json::json!({"op":"pin_token","id":v["ok"]["id"],"code":v["ok"]["code"]}).to_string()));
        return;
    }
    let t = |n: &str, r: serde_json::Value| { let s = Instant::now(); let o = e.call(&r.to_string()); println!("{n}: {:.1} ms, {} KB, {}", s.elapsed().as_secs_f64() * 1e3, o.len() / 1024, o.chars().take(160).collect::<String>()); o };
    let s = |op: &str| serde_json::json!({ "op": op });
    t("use server", serde_json::json!({"op":"use_server","server":{"id":"fake","name":"Test","url":a[1],"token":a[2],"section":"5"}}));
    t("sync", s("sync"));
    let l: serde_json::Value = serde_json::from_str(&t("library", s("library"))).unwrap();
    let l = serde_json::json!({ "ok": l["ok"]["albums"], "playlists": l["ok"]["playlists"], "collections": l["ok"]["collections"] });
    println!("{} albums, {} playlists, {} collections", l["ok"].as_array().unwrap().len(), l["playlists"].as_array().unwrap().len(), l["collections"].as_array().unwrap().len());
    println!("music libraries: {:?}", tinytunes::plex::Client::new("x".into()).music(&a[1], &a[2]));
    t("home", s("home"));
    t("playlist", serde_json::json!({"op":"playlist_tracks","id":l["playlists"][0]["id"]}));
    t("tracks", serde_json::json!({"op":"tracks","albums":[l["ok"][3]["id"]]}));
    t("cover", serde_json::json!({"op":"cover","album":l["ok"][3]["id"],"size":800}));
    t("prepare", s("prepare_covers"));
    t("prepare again", s("prepare_covers"));
    let o = Instant::now(); tinytunes::Engine::open(a[3].as_ref(), "x"); println!("open: {:.1} ms", o.elapsed().as_secs_f64() * 1e3);
}
