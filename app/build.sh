#!/bin/bash
set -euo pipefail

APP_NAME="CaptureWord"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/app"
DIST_DIR="$PROJECT_DIR/dist"
BUNDLE_DIR="$DIST_DIR/$APP_NAME.app"

echo "=== Building $APP_NAME ==="
mkdir -p "$DIST_DIR"
BUILD_STAGE="$(mktemp -d "$DIST_DIR/.captureword-build.XXXXXX")"
trap 'rm -rf "$BUILD_STAGE"' EXIT
STAGED_BUNDLE="$BUILD_STAGE/$APP_NAME.app"
mkdir -p "$STAGED_BUNDLE/Contents/MacOS" "$STAGED_BUNDLE/Contents/Resources"
MODULE_CACHE="$APP_DIR/.build/module-cache"
mkdir -p "$MODULE_CACHE"

echo "--- Compiling the standalone macOS app ---"
ARCH="${CAPTUREWORD_ARCH:-$(uname -m)}"
xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macosx13.0" \
    -module-cache-path "$MODULE_CACHE" "$APP_DIR"/Sources/*.swift \
    -o "$STAGED_BUNDLE/Contents/MacOS/$APP_NAME"
cp -R "$APP_DIR/Resources/Interface" "$STAGED_BUNDLE/Contents/Resources/"
echo "--- Staging video tools ---"
bash "$APP_DIR/stage-video-tools.sh" "$ARCH" "$STAGED_BUNDLE/Contents/Resources/VideoTools"
echo "--- Staging FFmpeg ---"
bash "$APP_DIR/stage-ffmpeg.sh" "$ARCH" "$STAGED_BUNDLE/Contents/Resources/VideoTools"

# Create Info.plist
cat > "$STAGED_BUNDLE/Contents/Info.plist" << 'PLIST'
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
    <string>1.1.19</string>
    <key>CFBundleVersion</key>
    <string>24</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>CaptureWord 在没有可读字幕时，用本机语音识别将视频对白转为文字。</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright 2026. All rights reserved.</string>
</dict>
</plist>
PLIST

echo "--- Generating app icon ---"
sips -s format icns "$APP_DIR/icon/app-icon.png" --out "$STAGED_BUNDLE/Contents/Resources/AppIcon.icns" >/dev/null

# Also create a PkgInfo
echo -n "APPL????" > "$STAGED_BUNDLE/Contents/PkgInfo"

codesign --force --sign - "$STAGED_BUNDLE"
rm -rf "$BUNDLE_DIR"
mv "$STAGED_BUNDLE" "$BUNDLE_DIR"

echo ""
echo "=== Build complete ==="
echo "App: $BUNDLE_DIR"
echo ""
echo "To install:"
echo "  cp -R $BUNDLE_DIR /Applications/"
echo ""
echo "To run directly:"
echo "  open $BUNDLE_DIR"
