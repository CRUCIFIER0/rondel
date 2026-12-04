#!/bin/zsh
# Builds Rondel.app, signs it, installs it to ~/Applications and (re)launches it.
#   ./build.sh               build + install + launch
#   ./build.sh --no-run      build only (output in ./build)
#   ./build.sh --no-tools    skip bundling ffmpeg/pandoc (faster dev builds; uses Homebrew's copies)
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Rondel"
APP="build/$APP_NAME.app"
RUN=1; TOOLS=1
for arg in "$@"; do
  case "$arg" in
    --no-run) RUN=0 ;;
    --no-tools) TOOLS=0 ;;
  esac
done

# A stable signing identity keeps Accessibility/Automation grants valid across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
IDENTITY="${IDENTITY:--}"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Rondel" "$APP/Contents/MacOS/Rondel"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# --- Shortcuts: App Intents metadata --------------------------------------------------------
# Xcode normally does this. We re-typecheck the module to emit "const values", then run Apple's
# metadata processor, which writes Metadata.appintents for Shortcuts/Siri to discover our intents.
INTENTS=build/intents
rm -rf "$INTENTS"; mkdir -p "$INTENTS"
SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macos26.0"
SOURCES=(Sources/Rondel/*.swift)
printf '%s\n' "${SOURCES[@]:A}" > "$INTENTS/sources.txt"
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider","_IntentValueRepresentable","_AssistantIntentsProvider","_GenerativeFunctionExtractable","IntentValueQuery","Resolver","AppExtension"]' > "$INTENTS/protocols.json"
xcrun swiftc -sdk "$SDK" -target "$TARGET" -swift-version 5 -wmo -module-name Rondel \
  -typecheck -Xfrontend -const-gather-protocols-file -Xfrontend "$INTENTS/protocols.json" \
  -emit-const-values-path "$INTENTS/Rondel.swiftconstvalues" "${SOURCES[@]}" 2>"$INTENTS/typecheck.log" \
  || { echo "warning: const-value extraction failed (see $INTENTS/typecheck.log); Shortcuts actions skipped"; }
if [[ -f "$INTENTS/Rondel.swiftconstvalues" ]]; then
  echo "$PWD/$INTENTS/Rondel.swiftconstvalues" > "$INTENTS/constvals.txt"
  xcrun appintentsmetadataprocessor --output "$INTENTS/out" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
    --module-name Rondel --sdk-root "$SDK" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --platform-family macOS --deployment-target 26.0 --target-triple "$TARGET" \
    --source-file-list "$INTENTS/sources.txt" --swift-const-vals-list "$INTENTS/constvals.txt" \
    --binary-file "$APP/Contents/MacOS/Rondel" --force >/dev/null 2>"$INTENTS/metadata.log"
  if [[ -d "$INTENTS/out/Metadata.appintents" ]]; then
    cp -R "$INTENTS/out/Metadata.appintents" "$APP/Contents/Resources/"
    echo "Shortcuts actions: $(python3 -c "import json;print(', '.join(json.load(open('$INTENTS/out/Metadata.appintents/extract.actionsdata'))['actions']))")"
  fi
fi

# --- Bundled command-line tools (cached; rebuilt when Homebrew's versions change) ------------
if (( TOOLS )); then
  CACHE=build/tools
  STAMP="$( { /opt/homebrew/bin/ffmpeg -version 2>/dev/null | head -1; /opt/homebrew/bin/pandoc --version 2>/dev/null | head -1; /opt/homebrew/bin/cwebp -version 2>/dev/null; echo "$IDENTITY"; } | shasum | cut -c1-12)"
  if [[ ! -f "$CACHE/.stamp" || "$(cat "$CACHE/.stamp")" != "$STAMP" ]]; then
    echo "Bundling ffmpeg/pandoc/cwebp (first time takes ~20s)…"
    python3 scripts/bundle_tools.py "$CACHE" "$IDENTITY"
    echo "$STAMP" > "$CACHE/.stamp"
  fi
  cp -R "$CACHE/bin" "$CACHE/lib" "$APP/Contents/Resources/"
fi

codesign --force --sign "$IDENTITY" "$APP"
echo "Signed with: $IDENTITY · $(du -sh "$APP" | cut -f1)"

(( RUN )) || exit 0

DEST="$HOME/Applications/$APP_NAME.app"
mkdir -p "$HOME/Applications"
pkill -x Rondel 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
open "$DEST"
echo "Installed and launched: $DEST"
