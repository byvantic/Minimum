#!/bin/zsh
# Builds dist/Minimum.app: native binary + bundled interface + both models, signed and verified.
#
#   FORCE=1       rebuild even if Minimum is running from dist/ (quit it first when you can)
#   SIGN_ID=...   codesign identity (default: ad hoc "-"). An ad-hoc signature changes on every
#                 build, so macOS may ask for the microphone again; `tccutil reset Microphone
#                 au.com.vantic.minimum` clears a stale grant.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
APP=dist/Minimum.app
LLM=DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf
STT=ggml-base.en-q5_1.bin

# Replacing the bundle under a running app crashes it. Ask for a quit first.
if [ "${FORCE:-0}" != 1 ] && pgrep -f "/dist/Minimum\.app/Contents/MacOS/Minimum" >/dev/null 2>&1; then
    echo "Quit Minimum first (or run with FORCE=1)." >&2
    exit 1
fi

[ -f Vendor/llama.cpp/build/src/libllama.a ] && [ -f Vendor/whisper.cpp/build/src/libwhisper.a ] || scripts/build-engines.sh
{ [ -f "Model/$LLM" ] && [ -f "Model/$STT" ]; } || scripts/fetch-models.sh

# ~/Desktop is an iCloud Drive folder. The file provider stamps Finder metadata on whatever it holds,
# even inside a `.nosync` folder, and codesign refuses a bundle carrying it ("detritus not allowed").
# So the build output lives outside iCloud, in ~/Library/Developer/Minimum/dist, and `dist` points at it.
OUT="$HOME/Library/Developer/Minimum/dist"
if [ "$(readlink dist 2>/dev/null)" != "$OUT" ]; then
    echo "› build output lives in $OUT (outside iCloud)"
    mkdir -p "$OUT"
    rm -rf dist dist.nosync
    ln -s "$OUT" dist
fi

echo "› interface"
LOG=$(mktemp /private/tmp/minimum-ui.XXXXXX)
(cd ui && { [ -d node_modules ] || npm ci; } && npm run build) >"$LOG" 2>&1 || { cat "$LOG"; rm -f "$LOG"; exit 1; }
rm -f "$LOG"

echo "› native"
swift build -c release

echo "› bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Model"
# cp -X leaves extended attributes (quarantine, Finder info) behind.
cp -X .build/release/Minimum "$APP/Contents/MacOS/Minimum"
cp -X Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp -X Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -RX ui/dist "$APP/Contents/Resources/ui"
# Clean the bundle BEFORE the models are linked in: they are hard links to Model/, and sharing
# their inode means stripping attributes here would also strip them from the originals.
xattr -cr "$APP"
# Hard links keep the 2.6 GB model from being copied twice on the same disk.
for f in Model/$LLM Model/$STT; do
    ln "$f" "$APP/Contents/Resources/Model/" 2>/dev/null || cp -X "$f" "$APP/Contents/Resources/Model/"
done

# A bundle that is missing a piece must fail here, not on the user's Mac.
for f in "$APP/Contents/MacOS/Minimum" "$APP/Contents/Info.plist" "$APP/Contents/Resources/ui/index.html" \
         "$APP/Contents/Resources/Model/$LLM" "$APP/Contents/Resources/Model/$STT"; do
    [ -s "$f" ] || { echo "Bundle is missing $f" >&2; exit 1; }
done

echo "› sign"
codesign --force --deep --sign "${SIGN_ID:--}" --entitlements Resources/Minimum.entitlements "$APP"
if ! codesign --verify --deep --strict "$APP"; then
    echo "Signature check failed for $APP." >&2
    echo "If iCloud re-stamped the bundle, make sure dist is a symlink to ~/Library/Developer/Minimum/dist and rebuild." >&2
    exit 1
fi
du -sh "$APP"
echo "✓ $ROOT/$APP"
