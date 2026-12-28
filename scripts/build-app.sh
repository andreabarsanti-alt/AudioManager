#!/bin/zsh
# Build "AudioManager.app" twice, each with its zip:
#   build/AudioManager.app               Apple silicon + Intel  AudioManager.zip (the name the updater of 0.0.3 and earlier knows)
#   build/AppleSilicon/AudioManager.app  Apple silicon only     AudioManager-AppleSilicon.zip
# Needs the Xcode Command Line Tools (xcode-select --install); full Xcode is not required.
set -euo pipefail
cd "$(dirname "$0")/.."

# The two architectures build at the same time, each in its own folder.
pids=()
for a in arm64 x86_64; do
    swift build -c release --package-path app --arch $a --scratch-path app/.build/$a & pids+=($!)
done
for p in $pids; do wait $p; done

# Chromaprint's own fpcalc (audio fingerprints), checked against the known checksum.
FP=chromaprint-fpcalc-1.6.2-macos-universal
if [[ ! -x app/.build/$FP/fpcalc ]]; then
    curl -fsSL -o app/.build/$FP.tar.gz https://github.com/acoustid/chromaprint/releases/download/v1.6.2/$FP.tar.gz
    echo "53d9368f96017fb288d74f6ed4d928f7bbbfb2ff81e69b4ef67b6ceeb217d9b2  app/.build/$FP.tar.gz" | shasum -a 256 -c -s || { rm app/.build/$FP.tar.gz; echo "error: fpcalc is not the expected file"; exit 1; }
    tar xzf app/.build/$FP.tar.gz -C app/.build
fi

OUT=${OUT:-build}      # releases are built in dist/, so that a copy running from build/ is left alone
APP="$OUT/AudioManager.app"
SLIM="$OUT/AppleSilicon/AudioManager.app"
rm -rf "$APP" "$SLIM" $OUT/AudioManager{,-AppleSilicon}.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources/web" "$APP/Contents/Helpers"
cp app/.build/$FP/fpcalc "$APP/Contents/Helpers/"
lipo -create app/.build/{arm64,x86_64}/release/AudioManager -output "$APP/Contents/MacOS/AudioManager"
cp -R app/.build/arm64/release/whisper.framework "$APP/Contents/Frameworks/"
cp app/Info.plist "$APP/Contents/"
cp THIRD-PARTY.txt "$APP/Contents/Resources/"
cp web/* "$APP/Contents/Resources/web/"

cp app/AppIcon.icns "$APP/Contents/Resources/"    # regenerate with: swift scripts/make-icon.swift

# The same app without the Intel code.
mkdir -p "$OUT/AppleSilicon"
cp -R "$APP" "$SLIM"
for f in MacOS/AudioManager Helpers/fpcalc Frameworks/whisper.framework/Versions/A/whisper; do
    lipo "$APP/Contents/$f" -thin arm64 -output "$SLIM/Contents/$f"
done

# Ad-hoc signature: enough to run locally; another Mac needs "Open Anyway" once.
codesign --force -s - "$APP/Contents/Helpers/fpcalc" "$SLIM/Contents/Helpers/fpcalc"
codesign --force --deep -s - "$APP"
codesign --force --deep -s - "$SLIM"
ditto -c -k --keepParent "$APP" $OUT/AudioManager.zip
ditto -c -k --keepParent "$SLIM" $OUT/AudioManager-AppleSilicon.zip
echo "Built $APP, $SLIM and their zips in $OUT/"
