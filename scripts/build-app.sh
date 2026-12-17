#!/bin/zsh
# Builds dist/Minimum.app: native binary + bundled interface + both models.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
APP=dist/Minimum.app

[ -f Vendor/llama.cpp/build/src/libllama.a ] && [ -f Vendor/whisper.cpp/build/src/libwhisper.a ] || scripts/build-engines.sh
[ -f Model/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf ] || scripts/fetch-models.sh

echo "› interface"
(cd ui && { [ -d node_modules ] || npm ci; } && npm run build >/dev/null)

echo "› native"
swift build -c release

echo "› bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Model"
cp .build/release/Minimum "$APP/Contents/MacOS/Minimum"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R ui/dist "$APP/Contents/Resources/ui"
# Hard links keep the 2.6 GB model from being copied twice on the same disk.
for f in Model/*.gguf Model/*.bin; do ln "$f" "$APP/Contents/Resources/Model/" 2>/dev/null || cp "$f" "$APP/Contents/Resources/Model/"; done

codesign --force --deep --sign - --entitlements Resources/Minimum.entitlements "$APP"
du -sh "$APP"
echo "✓ $ROOT/$APP"
