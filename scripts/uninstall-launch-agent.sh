#!/bin/sh
set -eu

PLIST="$HOME/Library/LaunchAgents/local.japanese-capture.plist"

launchctl unload "$PLIST" >/dev/null 2>&1 || true
rm -f "$PLIST"

echo "Uninstalled launch agent: $PLIST"
