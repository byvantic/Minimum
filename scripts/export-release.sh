#!/bin/bash
# Builds Minimum, signs it with the Developer ID Application certificate (hardened runtime, secure
# timestamp), has Apple notarise it, staples the ticket, and puts "Minimum 1.0.app" on the Desktop.
# The working folder is left as it is.
#
# One-time setup:
#   1. Xcode › Settings › Accounts: sign in, select the team, Manage Certificates › + › Developer ID Application.
#   2. xcrun notarytool store-credentials minimum --apple-id <apple id> --team-id <team id>
#      (it asks for an app-specific password from account.apple.com)
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Minimum 1.0"
PROFILE="${NOTARY_PROFILE:-minimum}"
OUT="$HOME/Library/Developer/Minimum/release"          # outside iCloud, so nothing stamps the bundle
DEST="$HOME/Desktop/$NAME.app"

ID="$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -1)"
if [ -z "$ID" ]; then
    echo "No Developer ID Application certificate in the keychain (see step 1 at the top of this script)." >&2
    exit 1
fi
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "No notarytool profile \"$PROFILE\" (see step 2 at the top of this script)." >&2
    exit 1
fi
echo "› signing as: $ID"

./scripts/build-app.sh

rm -rf "$OUT"; mkdir -p "$OUT"
APP="$OUT/$NAME.app"
ditto --norsrc --noextattr dist/Minimum.app "$APP"
xattr -cr "$APP"

echo "› sign"
codesign --force --options runtime --timestamp \
    --entitlements Resources/Minimum.entitlements --sign "$ID" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "› notarise (this uploads the app to Apple and waits; a few minutes for 2.5 GB)"
ditto -c -k --keepParent "$APP" "$OUT/$NAME.zip"
xcrun notarytool submit "$OUT/$NAME.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm -f "$OUT/$NAME.zip"

echo "› check"
spctl --assess --type execute --verbose=2 "$APP"

rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "✓ $DEST"
