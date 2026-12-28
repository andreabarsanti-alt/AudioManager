#!/bin/zsh
# Build "AudioManager.app" (universal: Apple silicon + Intel) into build/ and zip it.
# Needs the Xcode Command Line Tools (xcode-select --install); full Xcode is not required.
set -euo pipefail
cd "$(dirname "$0")/.."

# The two architectures build at the same time, each in its own folder.
pids=()
for a in arm64 x86_64; do
    swift build -c release --package-path app --arch $a --scratch-path app/.build/$a & pids+=($!)
done
for p in $pids; do wait $p; done

OUT=${OUT:-build}      # releases are built in dist/, so that a copy running from build/ is left alone
APP="$OUT/AudioManager.app"
rm -rf "$APP" $OUT/AudioManager.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources/web"
lipo -create app/.build/{arm64,x86_64}/release/AudioManager -output "$APP/Contents/MacOS/AudioManager"
cp -R app/.build/arm64/release/whisper.framework "$APP/Contents/Frameworks/"
cp app/Info.plist "$APP/Contents/"
cp THIRD-PARTY.txt "$APP/Contents/Resources/"
cp web/* "$APP/Contents/Resources/web/"

cp app/AppIcon.icns "$APP/Contents/Resources/"    # regenerate with: swift scripts/make-icon.swift

# Ad-hoc signature: enough to run locally; another Mac needs "Open Anyway" once.
codesign --force --deep -s - "$APP"
ditto -c -k --keepParent "$APP" $OUT/AudioManager.zip
echo "Built $APP and $OUT/AudioManager.zip"
