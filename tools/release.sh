#!/bin/bash
# Makes a version for other people in build/release: the Mac app checked by Apple, the Android app, and the lists their copies look at.
# With --publish it also goes on GitHub, and everyone's app finds it within a day.
#   NOTES  a file saying what's new, shown on GitHub
set -euo pipefail
cd "$(dirname "$0")/.."
repo=matthewlyle/monorail; out=$PWD/build/release; version=$(git rev-list --count HEAD); tag=v0.1.$version
stop() { echo "$1" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || stop "Commit first. The version number is the number of commits."
if [ "${1:-}" = --publish ]; then
  git fetch -q origin
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || stop "Push first, so the version on GitHub has its code."
  [ "$(gh repo view $repo --json visibility -q .visibility)" = PUBLIC ] || stop "The repo is private, so nobody's app could reach the update."
  ! gh release view "$tag" -R $repo >/dev/null 2>&1 || stop "$tag is already on GitHub."
fi
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}" JAVA_HOME="${JAVA_HOME:-$HOME/.local/share/mise/installs/java/openjdk-17}"
rm -rf "$out"; mkdir -p "$out"

(cd android && ./gradlew --console=plain -q assembleRelease)
cp android/app/build/outputs/apk/release/app-release.apk "$out/Monorail.apk" || stop "The Android app came out unsigned. Its key is missing."
"$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)/apksigner" verify "$out/Monorail.apk"
echo "{\"version\":$version}" > "$out/android.json"

bash mac/dmg.sh --notarize
cp build/share/Monorail.dmg "$out/"
# The private half of the update key is in this Mac's keychain, under "tinytunes".
mac/.build/artifacts/sparkle/Sparkle/bin/generate_appcast --account tinytunes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/$repo/releases/download/$tag/" -o "$out/appcast.xml" "$out"
grep -q edSignature "$out/appcast.xml" || stop "The Mac update isn't signed."
ls -lh "$out"

if [ "${1:-}" = --publish ]; then
  notes=(--generate-notes); [ -z "${NOTES:-}" ] || notes=(--notes-file "$NOTES")
  # Hidden until every file is there, because apps look for them by name.
  gh release create "$tag" -R $repo --draft --title "Monorail 0.1 ($version)" "${notes[@]}" --target "$(git rev-parse HEAD)" "$out"/{Monorail.dmg,Monorail.apk,android.json,appcast.xml}
  gh release edit "$tag" -R $repo --draft=false --latest
fi
