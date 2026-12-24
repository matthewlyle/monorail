#!/bin/bash
# Run before committing: builds every app here, tests the engine, and reads words.txt and docs/platforms.md. Nothing is opened or installed.
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"
out=$PWD/build/check; mkdir -p "$out"; rm -f "$out"/*.failed

try() { # try <name> <command…>
  local log="$out/${1// /-}.log"
  if (shift; "$@") >"$log" 2>&1; then echo "ok    $1"; else echo "FAIL  $1: $log"; touch "$out/${1// /-}.failed"; fi
}
engine() { (cd engine && cargo test); }
mac() { TINYTUNES_OUT="$out" bash mac/build.sh; }
iphone() {
  bash tools/check_shared.sh && xcodebuild -project ios/tinytunes.xcodeproj -scheme tinytunes -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$out/iphone" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
}
# Java 17 comes from mise on this Mac, which only sets it in a terminal.
android() {
  export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}" JAVA_HOME="${JAVA_HOME:-$HOME/.local/share/mise/installs/java/openjdk-17}"
  (cd android && ./gradlew --console=plain assembleDebug)
}
# Every feature says something about every platform, in the table's own words.
table() {
  awk -F'|' '
    /^\| / && $2 !~ /^ (Feature|\*\*)/ {
      n++
      if (NF != 6) { print "wrong number of columns:" $2; bad = 1; next }
      for (i = 3; i <= 5; i++) if ($i !~ /^ (Yes|To do|Later|Ask|(No|Untested): .+) $/) { print $2 "has \"" $i "\""; bad = 1 }
    }
    END { if (!n) { print "no features found"; bad = 1 } exit bad }' docs/platforms.md
}

try "engine" engine & try "Mac" mac & try "iPhone" iphone & try "platform table" table & try "words" python3 tools/words.py --check &
if [ -d android ]; then try "Android" android & else echo "--    Android: not on this branch"; fi
wait
awk -F'|' '/^\| / && /To do|Ask|Untested/ { split("x x Mac iPhone Android", p, " "); for (i = 3; i <= 5; i++) if ($i ~ /To do|Ask|Untested/) { gsub(/^ | $/, "", $i); gsub(/^ | $/, "", $2); printf "      %s, %s: %s\n", $2, p[i], $i } }' docs/platforms.md | sort -t: -k2 | (IFS= read -r l && { echo "Still open:"; echo "$l"; cat; })
! ls "$out"/*.failed >/dev/null 2>&1
