//! Carries requests from Kotlin to the engine and back. Text goes as UTF-8 bytes, because Java's own strings mangle emoji.
use jni::{EnvUnowned, errors::ThrowRuntimeExAndDefault, objects::{JByteArray, JClass}, sys::jlong};
use std::path::Path;
use tinytunes::App;

const CRASH: &[u8] = br#"{"error":"crash"}"#;

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_matthewlyle_tinytunes_Native_open<'a>(mut env: EnvUnowned<'a>, _: JClass<'a>, folder: JByteArray<'a>, client: JByteArray<'a>) -> jlong {
    env.with_env(|env| -> jni::errors::Result<_> {
        let text = |b: &JByteArray| env.convert_byte_array(b).map(|b| String::from_utf8_lossy(&b).into_owned());
        let (folder, client) = (text(&folder)?, text(&client)?);
        Ok(Box::into_raw(Box::new(App::open(Path::new(&folder), &client))) as jlong)
    }).resolve::<ThrowRuntimeExAndDefault>()
}

/// `app` came from `open`, and is never let go of.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_matthewlyle_tinytunes_Native_call<'a>(mut env: EnvUnowned<'a>, _: JClass<'a>, app: jlong, request: JByteArray<'a>) -> JByteArray<'a> {
    env.with_env(|env| -> jni::errors::Result<_> {
        let request = env.convert_byte_array(&request)?;
        let app = unsafe { &*(app as *const App) };
        let reply = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| app.call(&String::from_utf8_lossy(&request))));
        env.byte_array_from_slice(reply.as_deref().map_or(CRASH, str::as_bytes))
    }).resolve::<ThrowRuntimeExAndDefault>()
}
