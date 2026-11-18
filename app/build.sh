#!/bin/bash
set -euo pipefail

APP_NAME="CaptureWord"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/app"
DIST_DIR="$PROJECT_DIR/dist"
BUNDLE_DIR="$DIST_DIR/$APP_NAME.app"

echo "=== Building $APP_NAME ==="

# Step 1: Build Node.js binary
NODE_BINARY="$DIST_DIR/japanese-capture-server"
echo "--- Building Node.js server binary ---"
mkdir -p "$DIST_DIR"
SERVER_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/captureword-server.XXXXXX")"
trap 'rm -rf "$SERVER_STAGE"' EXIT
cp "$PROJECT_DIR/server.js" "$SERVER_STAGE/"
cp -R "$PROJECT_DIR/lib" "$SERVER_STAGE/"
# pkg automatically embeds files it finds in the source tree, including local config.
(
    cd "$SERVER_STAGE"
    pkg server.js --targets node22-macos-arm64 --output "$NODE_BINARY"
)
echo "Node.js binary: $NODE_BINARY"

# Step 2: Build Swift app
echo "--- Building Swift app ---"
cd "$APP_DIR"
swift build -c release --arch arm64 2>&1
SWIFT_BINARY="$APP_DIR/.build/arm64-apple-macosx/release/$APP_NAME"
echo "Swift binary: $SWIFT_BINARY"

# Step 3: Create .app bundle
echo "--- Creating .app bundle ---"
rm -rf "$BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR/Contents/MacOS"
mkdir -p "$BUNDLE_DIR/Contents/Resources"

# Copy binaries
cp "$SWIFT_BINARY" "$BUNDLE_DIR/Contents/MacOS/$APP_NAME"
cp "$NODE_BINARY" "$BUNDLE_DIR/Contents/MacOS/japanese-capture-server"
chmod +x "$BUNDLE_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$BUNDLE_DIR/Contents/MacOS/japanese-capture-server"

# Create Info.plist
cat > "$BUNDLE_DIR/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>CaptureWord</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.captureword.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>CaptureWord</string>
    <key>CFBundleDisplayName</key>
    <string>CaptureWord</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright 2026. All rights reserved.</string>
</dict>
</plist>
PLIST

# Step 4: Copy app icon from pre-made source (user downloads from Noun Project)
echo "--- Generating app icon ---"
ICON_DIR="$APP_DIR/.build/iconset"
ICON_SRC="$APP_DIR/icon"

if [ ! -f "$ICON_SRC/app-icon.png" ]; then
    echo "WARNING: $ICON_SRC/app-icon.png not found."
    echo "Download it from https://thenounproject.com/icon/net-fishing-8372344/"
    echo "Set background #2F9ED2, white lines, size 1024x1024, save as app/icon/app-icon.png"
    exit 1
fi

rm -rf "$ICON_DIR"
mkdir -p "$ICON_DIR"

# Generate all iconset sizes from the source (use temp dir for iconutil compatibility)
ICONSET_TMP="/tmp/captureword_iconset_$$.iconset"
rm -rf "$ICONSET_TMP"
mkdir "$ICONSET_TMP"
sips -z 16 16 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_16x16.png" >/dev/null 2>&1
sips -z 32 32 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_16x16@2x.png" >/dev/null 2>&1
sips -z 32 32 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_32x32.png" >/dev/null 2>&1
sips -z 64 64 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_32x32@2x.png" >/dev/null 2>&1
sips -z 128 128 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_128x128.png" >/dev/null 2>&1
sips -z 256 256 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_128x128@2x.png" >/dev/null 2>&1
sips -z 256 256 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_256x256.png" >/dev/null 2>&1
sips -z 512 512 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_256x256@2x.png" >/dev/null 2>&1
sips -z 512 512 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_512x512.png" >/dev/null 2>&1
sips -z 1024 1024 "$ICON_SRC/app-icon.png" --out "$ICONSET_TMP/icon_512x512@2x.png" >/dev/null 2>&1

# Re-encode to strip EXIF/XMP metadata that iconutil rejects
for f in "$ICONSET_TMP"/*.png; do
    sips -s format png "$f" --out "${f}.clean" >/dev/null 2>&1 && mv "${f}.clean" "$f"
done

# Create .icns
if ! iconutil -c icns -o "$BUNDLE_DIR/Contents/Resources/AppIcon.icns" "$ICONSET_TMP" 2>/dev/null; then
    echo "WARNING: iconutil failed, app icon will be default"
fi
rm -rf "$ICONSET_TMP" "$ICON_DIR"

# Copy menu bar icon
if [ -f "$ICON_SRC/menubar-icon.png" ]; then
    cp "$ICON_SRC/menubar-icon.png" "$BUNDLE_DIR/Contents/Resources/menubar-icon.png"
else
    echo "WARNING: $ICON_SRC/menubar-icon.png not found (menu bar icon will fall back to text)"
fi

echo "App icon created"

# Also create a PkgInfo
echo -n "APPL????" > "$BUNDLE_DIR/Contents/PkgInfo"

echo ""
echo "=== Build complete ==="
echo "App: $BUNDLE_DIR"
echo ""
echo "To install:"
echo "  cp -R $BUNDLE_DIR /Applications/"
echo ""
echo "To run directly:"
echo "  open $BUNDLE_DIR"
