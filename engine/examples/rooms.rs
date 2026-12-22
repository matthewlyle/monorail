//! Asks the pretend speakers to play one song from the pretend server: rooms <song id>
fn main() {
    let id = std::env::args().nth(1).unwrap();
    let e = tinytunes::Engine::open(std::env::temp_dir().join("tinytunes-rooms").as_ref(), "engine-check");
    let t = |r: serde_json::Value| { let o = e.call(&r.to_string()); println!("{}: {o}", r["op"]); serde_json::from_str::<serde_json::Value>(&o).unwrap() };
    t(serde_json::json!({"op":"use_server","server":{"id":"fake","name":"Test","url":"http://127.0.0.1:32499","token":"test","section":"5"}}));
    let room = t(serde_json::json!({"op":"rooms"}))["ok"][0]["id"].clone();
    t(serde_json::json!({"op":"room_play","room":room,"song":{"id":id,"part":format!("/library/parts/{id}/1/file.flac"),"title":"A","artist":"B & C","album":"D"},"at":60.0}));
    let person = |what: &str| { std::process::Command::new("curl").args(["-s", &format!("{}/do?{what}", std::env::var("TINYTUNES_SPEAKERS").unwrap())]).output().unwrap(); };
    t(serde_json::json!({"op":"room_state","room":room}));
    person("pause=1");
    t(serde_json::json!({"op":"room_state","room":room}));
    t(serde_json::json!({"op":"room_resume","room":room}));
    t(serde_json::json!({"op":"room_seek","room":room,"to":90.0}));
    t(serde_json::json!({"op":"room_state","room":room}));
    t(serde_json::json!({"op":"room_leave","room":room}));
}
