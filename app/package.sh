#!/bin/bash
set -euo pipefail

APP_NAME="CaptureWord"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_DIR/dist"
BUNDLE_DIR="$DIST_DIR/$APP_NAME.app"
DMG_DIR="$DIST_DIR/dmg"
DMG_FILE="$DIST_DIR/$APP_NAME.dmg"
# Ensure .app exists
if [ ! -d "$BUNDLE_DIR" ]; then
    echo "App bundle not found. Run build.sh first."
    exit 1
fi

VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUNDLE_DIR/Contents/Info.plist")}"
echo "=== Packaging $APP_NAME v$VERSION ==="

# Create DMG staging directory
rm -rf "$DMG_DIR"
mkdir -p "$DMG_DIR"
cp -R "$BUNDLE_DIR" "$DMG_DIR/"
ln -s /Applications "$DMG_DIR/Applications"

# Create DMG
rm -f "$DMG_FILE"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_FILE"

# Clean up staging
rm -rf "$DMG_DIR"

echo ""
echo "=== DMG created ==="
echo "File: $DMG_FILE"
echo "Size: $(du -sh "$DMG_FILE" | cut -f1)"
echo ""
echo "To distribute: share $DMG_FILE"
echo "Installation: open DMG, drag CaptureWord.app to Applications"
