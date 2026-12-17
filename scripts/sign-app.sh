#!/bin/bash
# Signs a built Minimum.app from the inside out: Sparkle's helpers, Sparkle.framework, then the app,
# all with the hardened runtime. Usage: sign-app.sh <path/to/Minimum.app> [identity]
#   identity: a codesigning identity (name or SHA-1). Default "-" (ad hoc, for local test builds only:
#   an ad-hoc signature changes on every build, so macOS forgets the microphone permission).
set -euo pipefail
APP="$1"; ID="${2:--}"
ENT="$(cd "$(dirname "$0")/.." && pwd)/Resources/Minimum.entitlements"
[ -f "$ENT" ] || ENT="$(dirname "$0")/Minimum.entitlements"    # when run from a release folder
# Ad hoc signatures carry no team, so the hardened runtime's library check would refuse Sparkle.framework:
# local test builds go without it. Real identities get the hardened runtime and a secure timestamp.
OPTS=(--options runtime --timestamp); [ "$ID" = "-" ] && OPTS=(--timestamp=none)
sign() { codesign --force "${OPTS[@]}" --sign "$ID" "$@"; }

FW="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$FW" ]; then
    B="$FW/Versions/B"
    sign "$B/XPCServices/Installer.xpc"
    sign --preserve-metadata=entitlements "$B/XPCServices/Downloader.xpc"
    sign "$B/Autoupdate"
    sign "$B/Updater.app"
    sign "$FW"
fi
sign --entitlements "$ENT" "$APP"
codesign --verify --deep --strict "$APP"
