#!/bin/bash
# Makes build/share/tinytunes.dmg to give to someone, signed with Matt's Developer ID.
# With --notarize it's also sent to Apple to be checked, so it opens on another Mac without a warning.
#   NOTARY_PROFILE  the name given to `xcrun notarytool store-credentials` (default: tvcap)
set -euo pipefail
cd "$(dirname "$0")/.."
share=$PWD/build/share; work=$(mktemp -d); dmg=$share/tinytunes.dmg; profile=${NOTARY_PROFILE:-tvcap}
trap 'rm -rf "$work"' EXIT
id=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ { print $2; exit }')
[ -n "$id" ] || { echo "No Developer ID certificate on this Mac." >&2; exit 1; }
mkdir -p "$share" "$work/dmg"
TINYTUNES_OUT="$work/dmg" bash mac/build.sh
codesign --force --options runtime --timestamp --sign "$id" "$work/dmg/tinytunes.app"
codesign --verify --deep --strict "$work/dmg/tinytunes.app"
ln -s /Applications "$work/dmg/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname tinytunes -srcfolder "$work/dmg" -fs HFS+ -format UDZO "$dmg"
codesign --timestamp --sign "$id" "$dmg"
if [ "${1:-}" = --notarize ]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait | tee "$work/notary.log"
  grep -q 'status: Accepted' "$work/notary.log" || { echo "Apple didn't accept it." >&2; exit 1; }
  xcrun stapler staple "$dmg"
fi
ls -lh "$dmg"
