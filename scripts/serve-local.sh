#!/bin/bash
# Serves the built releases the way GitHub will, so install.sh and in-app updates can be tested
# before anything is published:  scripts/serve-local.sh   (then see the commands it prints)
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${PORT:-8765}"
SITE="$HOME/Library/Developer/Minimum/site"
REL="$HOME/Library/Developer/Minimum/releases"
latest="$(ls "$REL" | sort -V | tail -1)"
[ -n "$latest" ] || { echo "No releases yet: run scripts/release.sh first." >&2; exit 1; }
rm -rf "$SITE"; mkdir -p "$SITE/releases/download" "$SITE/releases/latest/download"
for v in "$REL"/v*; do ln -s "$v" "$SITE/releases/download/$(basename "$v")"; done
for f in Minimum.zip Minimum.zip.sha256; do ln -s "$REL/$latest/$f" "$SITE/releases/latest/download/$f"; done
cp install.sh uninstall.sh "$SITE/"; cp "$REL/$latest/appcast.xml" "$SITE/appcast.xml"
echo "Serving $latest on http://127.0.0.1:$PORT"
echo "  install: curl -fsSL http://127.0.0.1:$PORT/install.sh | MINIMUM_BASE_URL=http://127.0.0.1:$PORT bash"
echo "  updates: defaults write au.com.vantic.minimum MinimumFeedURL http://127.0.0.1:$PORT/appcast.xml"
exec python3 -I -m http.server "$PORT" --bind 0.0.0.0 --directory "$SITE"
