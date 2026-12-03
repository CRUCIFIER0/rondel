#!/bin/zsh
# Builds PDF Orbit.app, signs it, installs it to ~/Applications and (re)launches it.
#   ./build.sh            build + install + launch
#   ./build.sh --no-run   build only (output in ./build)
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PDF Orbit"
APP="build/$APP_NAME.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/PDFOrbit"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PDFOrbit"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# A stable signing identity keeps Accessibility/Automation grants valid across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
codesign --force --deep --sign "${IDENTITY:--}" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"

[[ "${1:-}" == "--no-run" ]] && exit 0

DEST="$HOME/Applications/$APP_NAME.app"
mkdir -p "$HOME/Applications"
pkill -x PDFOrbit 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
open "$DEST"
echo "Installed and launched: $DEST"
