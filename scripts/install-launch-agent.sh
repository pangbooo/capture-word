#!/bin/sh
set -eu

TOOL_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PLIST="$HOME/Library/LaunchAgents/local.japanese-capture.plist"
NODE_BIN=$(command -v node)

mkdir -p "$HOME/Library/LaunchAgents"

cat > "$PLIST" <<EOF_PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.japanese-capture</string>

  <key>ProgramArguments</key>
  <array>
    <string>$NODE_BIN</string>
    <string>$TOOL_DIR/server.js</string>
  </array>

  <key>WorkingDirectory</key>
  <string>$TOOL_DIR</string>

  <key>RunAtLoad</key>
  <true/>

  <key>KeepAlive</key>
  <true/>

  <key>StandardOutPath</key>
  <string>$HOME/Library/Logs/japanese-capture.out.log</string>

  <key>StandardErrorPath</key>
  <string>$HOME/Library/Logs/japanese-capture.err.log</string>
</dict>
</plist>
EOF_PLIST

launchctl unload "$PLIST" >/dev/null 2>&1 || true
launchctl load "$PLIST"

echo "Installed launch agent: $PLIST"
echo "Service logs:"
echo "  $HOME/Library/Logs/japanese-capture.out.log"
echo "  $HOME/Library/Logs/japanese-capture.err.log"
