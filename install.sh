#!/bin/bash
# Installs Minimum in your Applications folder.
#
#   curl -fsSL https://raw.githubusercontent.com/byvantic/Minimum/main/install.sh | bash
#
# It downloads the latest release, checks it against its published SHA-256 and its code signature,
# installs Minimum.app in /Applications (or ~/Applications when this account can't write there),
# registers it with macOS so it appears in Launchpad and Spotlight, and opens it. To remove it, drag
# it to the Bin like any other app. The model itself is downloaded by the app on first launch.
set -euo pipefail

BASE="${MINIMUM_BASE_URL:-https://github.com/byvantic/Minimum}"
ID="au.com.vantic.minimum"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -w /Applications ]; then APPS=/Applications; else APPS="$HOME/Applications"; mkdir -p "$APPS"; fi
DEST="$APPS/Minimum.app"
is_minimum() { [ "$(defaults read "$1/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "$ID" ]; }

bold=$'\033[1m'; dim=$'\033[2m'; off=$'\033[0m'
step() { printf '%s›%s %s\n' "$dim" "$off" "$*"; }
fail() { printf '\n%s✗ %s%s\n' "$bold" "$*" "$off" >&2; exit 1; }

printf '\n%sMinimum%s %s· unrestricted local AI%s\n\n' "$bold" "$off" "$dim" "$off"

[ "$(uname -s)" = Darwin ] || fail "Minimum is a Mac app."
[ "$(uname -m)" = arm64 ] || fail "Minimum needs a Mac with Apple silicon (M1 or newer)."
mem_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
[ "$mem_gb" -ge 8 ] || fail "Minimum needs at least 8 GB of unified memory (this Mac has ${mem_gb} GB)."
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

# Never replace someone else's app that happens to be called Minimum.
if [ -e "$DEST" ] && ! is_minimum "$DEST"; then
    fail "There's already a different app called Minimum in $APPS. Move it, then run the command again."
fi

step "Installing in $APPS"
rm -rf "$DEST"
ditto "$tmp/app/Minimum.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
# One copy only: an older install elsewhere is removed so Launchpad and Spotlight show just this one.
for old in "/Applications/Minimum.app" "$HOME/Applications/Minimum.app" "$HOME/Desktop/Minimum.app"; do
    if [ "$old" != "$DEST" ] && [ -d "$old" ] && is_minimum "$old"; then rm -rf "$old"; fi
done
"$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true

step "Opening it"
open "$DEST"

printf '\n%s✓ Minimum is installed in %s.%s\n' "$bold" "$APPS" "$off"
printf '%s  On first launch it downloads Minimum 1.0 once, in the size that suits this Mac (1.2 GB to 35 GB). After that it runs offline.%s\n\n' "$dim" "$off"
