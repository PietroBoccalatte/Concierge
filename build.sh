#!/usr/bin/env bash
# Builds "Paper Finder.app" into ./dist
#   ./build.sh              build for this Mac's architecture
#   UNIVERSAL=1 ./build.sh  build for Apple Silicon + Intel (needs full Xcode)
set -euo pipefail
cd "$(dirname "$0")"

APP="Paper Finder"
BIN="PaperFinder"
ARCHS=()
if [ "${UNIVERSAL:-0}" = "1" ]; then ARCHS=(--arch arm64 --arch x86_64); fi

# Bake brandkit.json in as the built-in defaults
python3 tools/embed_brandkit.py

echo "Building…"
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN_DIR="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"

OUT="dist/$APP.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN_DIR/$BIN" "$OUT/Contents/MacOS/$BIN"
cp Resources/concierge.icns "$OUT/Contents/Resources/concierge.icns"

cat > "$OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Paper Finder</string>
    <key>CFBundleDisplayName</key><string>Paper Finder</string>
    <key>CFBundleIdentifier</key><string>com.local.paperfinder</string>
    <key>CFBundleExecutable</key><string>PaperFinder</string>
    <key>CFBundleIconFile</key><string>concierge</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS will run it locally.
codesign --force --sign - "$OUT"

echo
echo "Done: $(pwd)/$OUT"
echo "Run:  open \"$OUT\"   (or drag it into /Applications)"
