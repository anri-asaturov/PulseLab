#!/bin/bash
# Builds and signs build/PulseLab.app for this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/PulseLab.app
# macOS ties the removable-drive permission to the signature, so a real identity keeps it across
# rebuilds. "-" signs without one and macOS asks again after each build.
IDENTITY="${IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"

swift build -c release --product PulseLab
BIN="$(swift build -c release --show-bin-path)/PulseLab"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PulseLab"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp ThirdParty/SidePulse-LICENSE.txt "$APP/Contents/Resources/"

codesign --force --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
