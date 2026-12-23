#!/bin/bash
# Builds build/tinytunes.app. `./build.sh run` opens it too.
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=26.0
# rustup's cargo reads engine/rust-toolchain.toml. mise's stops when no Rust version is set.
export PATH="$HOME/.cargo/bin:$PATH"
# Leaves this Mac's folders out of the app.
export RUSTFLAGS="--remap-path-prefix=$HOME=~"
(cd ../engine && cargo build --release --quiet)
# SwiftPM doesn't notice when only the engine changed.
bin=$(swift build -c release --show-bin-path)
[ ../engine/target/release/libtinytunes.a -nt "$bin/tinytunes" ] && rm -f "$bin/tinytunes"
swift build -c release --quiet
# TINYTUNES_OUT builds a copy somewhere else, for checks.
app=${TINYTUNES_OUT:-../build}/tinytunes.app
mkdir -p "$app/Contents/MacOS"
# A new file, so a copy that's open keeps running.
rm -f "$app/Contents/MacOS/tinytunes"
cp "$bin/tinytunes" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
# The icon, light, dark and tinted. The iPhone app uses the same file.
mkdir -p "$app/Contents/Resources"
xcrun actool ../icon/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null --errors --output-format human-readable-text >/dev/null
# Matt's personal team. A steady signature keeps the Keychain from asking again after every build.
codesign --force --options runtime --sign 9D7DE72FA740EBF56474417B6401A308F95B9E1F "$app"
if [ "${1:-}" = run ]; then open "$app"; fi
