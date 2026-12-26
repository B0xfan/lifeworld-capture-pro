#!/bin/zsh
# Builds "build/LifeWorld Capture Pro.app" for Apple chips and Intel, signed ad hoc. Runs in the cloud build;
# install.sh signs it with the Developer ID on the Mac. JOBS sets the compile jobs (default 2).
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/LifeWorld Capture Pro.app"
swift build -c release -j "${JOBS:-2}" --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/CapturePro"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/CapturePro"
cp App/Info.plist "$APP/Contents/Info.plist"
codesign --force --options runtime --entitlements App/CapturePro.entitlements -s - "$APP"
lipo -archs "$APP/Contents/MacOS/CapturePro"
echo "$APP"
