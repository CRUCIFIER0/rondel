#!/bin/zsh
# Packages build/Rondel.app into build/Rondel.dmg (drag-to-Applications window).
#   ./build.sh --no-run && scripts/make_dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Rondel.app
DMG=build/Rondel.dmg
[[ -d "$APP" ]] || { echo "Run ./build.sh --no-run first"; exit 1; }

STAGE="$(mktemp -d)/Rondel"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "Rondel" -srcfolder "$STAGE" -fs APFS -format ULFO -ov "$DMG" >/dev/null
rm -rf "$(dirname "$STAGE")"

IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}')"
[[ -n "$IDENTITY" ]] && codesign --force --sign "$IDENTITY" "$DMG"
echo "Done: $DMG ($(du -h "$DMG" | cut -f1))"
