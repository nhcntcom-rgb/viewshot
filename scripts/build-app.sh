#!/usr/bin/env bash
# Builds build/SnipLite.app (universal arm64 + x86_64) and a zip next to it.
# Usage: VERSION=0.1.0 scripts/build-app.sh
# Signing: ad-hoc by default; set SIGN_IDENTITY="Developer ID Application: ..." to sign for distribution.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCHS=(--arch arm64 --arch x86_64)

swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP=build/SnipLite.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SnipLiteMac" "$APP/Contents/MacOS/SnipLite"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/" || true

codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --verbose=2 "$APP"
lipo -info "$APP/Contents/MacOS/SnipLite"

(cd build && ditto -c -k --keepParent SnipLite.app "SnipLite-$VERSION-macOS.zip")
echo "Built build/SnipLite-$VERSION-macOS.zip"
