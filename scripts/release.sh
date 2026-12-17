#!/bin/bash
# Builds a signed Minimum release, ready to publish. Nothing is uploaded.
#
#   scripts/release.sh 1.0.1
#
# 1. Sets the version in Resources/Info.plist (the build number goes up by one).
# 2. Builds the app (scripts/build-app.sh, into ~/Library/Developer/Minimum/dist).
# 3. Signs it with SIGN_ID (a codesigning identity; "-", the default, signs ad hoc for testing). If the
#    identity is not in this Mac's keychain and SIGN_HOST names an ssh host that has it, the app is
#    signed there in a visible Terminal window and brought back.
# 4. Zips it, signs the zip with the Sparkle update key (keychain account "minimum"), writes the
#    SHA-256 the installer checks, and writes appcast.xml (the update feed); for a real GitHub release
#    it is also copied to the repo root, where installed copies read it.
#
# Output: ~/Library/Developer/Minimum/releases/v<version>/ and appcast.xml.
# RELEASE_BASE (default https://github.com/vanticstudio/minimum) is where the zip will be downloaded
# from: http://127.0.0.1:8765 for a local test (scripts/serve-local.sh).
#
# SIGN_ID and SIGN_HOST can live in scripts/release.local (not committed), for example:
#   SIGN_ID="<certificate SHA-1 or name>"
#   SIGN_HOST="<ssh host>"
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
[ -f scripts/release.local ] && . scripts/release.local

VERSION="${1:?usage: scripts/release.sh <version, e.g. 1.0.1>}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Version must look like 1.0.1" >&2; exit 1; }
BASE="${RELEASE_BASE:-https://github.com/vanticstudio/minimum}"
SIGN_ID="${SIGN_ID:--}"
SIGN_HOST="${SIGN_HOST:-}"
BIN=.build/artifacts/sparkle/Sparkle/bin
OUT="$HOME/Library/Developer/Minimum/releases/v$VERSION"
PLIST=Resources/Info.plist

echo "› version $VERSION"
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST") + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST"

./scripts/build-app.sh
APP_SRC="$HOME/Library/Developer/Minimum/dist/Minimum.app"
rm -rf "$OUT"; mkdir -p "$OUT"
ditto --norsrc --noextattr "$APP_SRC" "$OUT/Minimum.app"
APP="$OUT/Minimum.app"

echo "› sign"
if [ "$SIGN_ID" = "-" ] || security find-identity -v -p codesigning | grep -q "$SIGN_ID"; then
    scripts/sign-app.sh "$APP" "$SIGN_ID"
elif [ -z "$SIGN_HOST" ]; then
    echo "Signing identity $SIGN_ID is not in this keychain. Set SIGN_HOST to sign on another Mac." >&2; exit 1
else
    # The certificate lives on another Mac. Sign there in a visible Terminal window (its keychain is
    # unlocked in the logged-in session), then bring the app back and check the signature here.
    R="Library/Developer/MinimumSign"
    ssh "$SIGN_HOST" "rm -rf ~/$R && mkdir -p ~/$R"
    rsync -a "$APP/" "$SIGN_HOST:$R/Minimum.app/"
    scp -q scripts/sign-app.sh Resources/Minimum.entitlements "$SIGN_HOST:$R/"
    ssh "$SIGN_HOST" "cat > ~/$R/run.sh" <<EOF
#!/bin/bash
cd "\$HOME/$R"
exec > >(tee sign.log) 2>&1
echo "› Minimum $VERSION: signing"
xattr -cr Minimum.app
if ./sign-app.sh Minimum.app "$SIGN_ID"; then echo "✓ signed. This window can be closed."; touch done.ok
else echo "✗ signing failed"; touch done.fail; fi
EOF
    ssh "$SIGN_HOST" "chmod +x ~/$R/run.sh ~/$R/sign-app.sh && osascript -e 'tell application \"Terminal\" to do script \"\$HOME/$R/run.sh\"' >/dev/null"
    for _ in $(seq 1 120); do ssh "$SIGN_HOST" "test -e ~/$R/done.ok -o -e ~/$R/done.fail" && break; sleep 2; done
    ssh "$SIGN_HOST" "cat ~/$R/sign.log; test -f ~/$R/done.ok" || { echo "Signing on $SIGN_HOST failed." >&2; exit 1; }
    rm -rf "$APP"
    rsync -a "$SIGN_HOST:$R/Minimum.app/" "$APP/"
    ssh "$SIGN_HOST" "rm -rf ~/$R"
fi
codesign --verify --deep --strict "$APP"
codesign -dvv "$APP" 2>&1 | grep -E "^Authority=Apple|^TeamIdentifier" || true

echo "› package"
(cd "$OUT" && ditto -c -k --sequesterRsrc --keepParent Minimum.app Minimum.zip)
(cd "$OUT" && shasum -a 256 Minimum.zip > Minimum.zip.sha256)
SIG="$("$BIN/sign_update" --account minimum "$OUT/Minimum.zip")"       # sparkle:edSignature="…" length="…"
[[ "$SIG" == *edSignature* ]] || { echo "sign_update failed: $SIG" >&2; exit 1; }

echo "› appcast"
DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
cat > "$OUT/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Minimum</title>
    <item>
      <title>Minimum $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$BASE/releases/download/v$VERSION/Minimum.zip" type="application/octet-stream" $SIG />
    </item>
  </channel>
</rss>
EOF
# Only a real release (served from GitHub) becomes the feed every installed copy reads; a local test
# release keeps its feed next to its zip, for scripts/serve-local.sh.
if [ "$BASE" = "https://github.com/vanticstudio/minimum" ]; then cp "$OUT/appcast.xml" appcast.xml; fi
rm -rf "$APP"
ls -lh "$OUT"
echo "✓ Minimum $VERSION (build $BUILD) is ready in $OUT"
