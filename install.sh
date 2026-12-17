#!/bin/bash
# Installs Minimum on your Desktop.
#
#   curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/install.sh | bash
#
# It downloads the latest release, checks it against its published SHA-256 and its code signature,
# puts Minimum.app on your Desktop (replacing an older copy there) and opens it. Nothing else on your
# Mac is changed. The model itself is downloaded by the app on first launch.
set -euo pipefail

BASE="${MINIMUM_BASE_URL:-https://github.com/vanticstudio/minimum}"
DEST="$HOME/Desktop/Minimum.app"
ID="au.com.vantic.minimum"

bold=$'\033[1m'; dim=$'\033[2m'; off=$'\033[0m'
step() { printf '%s›%s %s\n' "$dim" "$off" "$*"; }
fail() { printf '\n%s✗ %s%s\n' "$bold" "$*" "$off" >&2; exit 1; }

printf '\n%sMinimum%s %s· unrestricted local AI%s\n\n' "$bold" "$off" "$dim" "$off"

[ "$(uname -s)" = Darwin ] || fail "Minimum is a Mac app."
[ "$(uname -m)" = arm64 ] || fail "Minimum needs a Mac with Apple silicon (M1 or newer)."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "Minimum needs macOS 14 Sonoma or newer (this Mac has $(sw_vers -productVersion))."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

step "Downloading the app"
curl -fL --progress-bar "$BASE/releases/latest/download/Minimum.zip" -o "$tmp/Minimum.zip" \
    || fail "Couldn't download Minimum. Check your internet connection and run the command again."
curl -fsSL "$BASE/releases/latest/download/Minimum.zip.sha256" -o "$tmp/Minimum.zip.sha256" \
    || fail "Couldn't download the release checksum. Run the command again."

step "Checking it"
expected="$(awk '{print $1}' "$tmp/Minimum.zip.sha256")"
actual="$(shasum -a 256 "$tmp/Minimum.zip" | awk '{print $1}')"
[ -n "$expected" ] && [ "$expected" = "$actual" ] \
    || fail "The download didn't match its checksum, so nothing was installed. Run the command again."
ditto -x -k "$tmp/Minimum.zip" "$tmp/app"
[ -d "$tmp/app/Minimum.app" ] || fail "The download didn't contain Minimum.app."
codesign --verify --deep --strict "$tmp/app/Minimum.app" 2>/dev/null \
    || fail "Minimum's code signature didn't check out, so nothing was installed."

# Replacing the app under a running copy would crash it: ask it to quit first (it unloads the model).
if pgrep -xq Minimum; then
    step "Closing the running copy"
    osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do pgrep -xq Minimum || break; sleep 1; done
    pgrep -xq Minimum && fail "Minimum is still open. Quit it, then run the command again."
fi

step "Putting Minimum on your Desktop"
rm -rf "$DEST"
ditto "$tmp/app/Minimum.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

step "Opening it"
open "$DEST"

printf '\n%s✓ Minimum is on your Desktop.%s\n' "$bold" "$off"
printf '%s  On first launch it downloads the Minimum 1.0 model (2.69 GB) once. After that it runs offline.%s\n\n' "$dim" "$off"
