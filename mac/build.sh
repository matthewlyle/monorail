#!/bin/bash
# Builds build/Monorail.app. `./build.sh run` opens it too.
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
app=${TINYTUNES_OUT:-../build}/Monorail.app
mkdir -p "$app/Contents/MacOS"
# A new file, so a copy that's open keeps running.
rm -f "$app/Contents/MacOS/Monorail"
cp "$bin/tinytunes" "$app/Contents/MacOS/Monorail"
cp Info.plist "$app/Contents/"
# The same number as Android's. Updates go by it.
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD)" "$app/Contents/Info.plist"
# Only a copy for other people has somewhere to look for updates. See dmg.sh.
[ -z "${TINYTUNES_FEED:-}" ] || plutil -replace SUFeedURL -string "$TINYTUNES_FEED" "$app/Contents/Info.plist"
# Sparkle, without the parts only a sandboxed app needs.
frameworks=$app/Contents/Frameworks; sparkle=$frameworks/Sparkle.framework
rm -rf "$frameworks"; mkdir -p "$frameworks"
ditto "$bin/Sparkle.framework" "$sparkle"
(cd "$sparkle" && rm -rf XPCServices Headers PrivateHeaders Modules Versions/B/{XPCServices,Headers,PrivateHeaders,Modules})
mkdir -p "$app/Contents/Resources"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle licence.txt"
# The icon, light, dark and tinted. The iPhone app uses the same file.
xcrun actool ../icon/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null --errors --output-format human-readable-text >/dev/null
# Matt's personal team. A steady signature keeps the Keychain from asking again after every build.
sign() { codesign --force --options runtime ${TINYTUNES_SIGN:+--timestamp} --sign "${TINYTUNES_SIGN:-9D7DE72FA740EBF56474417B6401A308F95B9E1F}" "$@"; }
sign "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign "$app"
if [ "${1:-}" = run ]; then open "$app"; fi
