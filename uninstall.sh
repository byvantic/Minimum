#!/bin/bash
# Removes Minimum, its downloaded model and its settings.
#
#   curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash
#
# Your conversations are kept unless you add --all:
#
#   curl -fsSL https://raw.githubusercontent.com/vanticstudio/minimum/main/uninstall.sh | bash -s -- --all
set -euo pipefail

ID="au.com.vantic.minimum"
SUPPORT="$HOME/Library/Application Support/Minimum"
ALL=0; [ "${1:-}" = "--all" ] && ALL=1

bold=$'\033[1m'; dim=$'\033[2m'; off=$'\033[0m'
step() { printf '%s›%s %s\n' "$dim" "$off" "$*"; }

if pgrep -xq Minimum; then
    step "Closing Minimum"
    osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do pgrep -xq Minimum || break; sleep 1; done
    pkill -x Minimum 2>/dev/null || true
fi

step "Removing the app"
for app in "$HOME/Desktop/Minimum.app" "$HOME/Applications/Minimum.app" "/Applications/Minimum.app"; do
    if [ -d "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)" = "$ID" ]; then
        rm -rf "$app"
    fi
done

step "Removing the model"
rm -rf "$SUPPORT/Models"

step "Removing settings and caches"
defaults delete "$ID" >/dev/null 2>&1 || true
rm -rf "$HOME/Library/Caches/$ID" "$HOME/Library/HTTPStorages/$ID" "$HOME/Library/WebKit/$ID" \
       "$HOME/Library/Saved Application State/$ID.savedState" "$HOME/Library/Preferences/$ID.plist"
tccutil reset Microphone "$ID" >/dev/null 2>&1 || true

if [ "$ALL" = 1 ]; then
    step "Removing your conversations"
    rm -rf "$SUPPORT"
    printf '\n%s✓ Minimum and everything it stored are gone.%s\n\n' "$bold" "$off"
else
    rmdir "$SUPPORT" 2>/dev/null || true
    printf '\n%s✓ Minimum is removed.%s\n' "$bold" "$off"
    [ -f "$SUPPORT/conversations.json" ] && \
        printf '%s  Your conversations are kept in %s. Run with --all to remove them too.%s\n' "$dim" "$SUPPORT" "$off"
    echo
fi
