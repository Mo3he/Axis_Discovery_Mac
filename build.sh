#!/usr/bin/env bash
# Builds a universal (arm64 + x86_64) "Axis Discovery.app" into ./build and zips it.
#
# Usage: ./build.sh [version] [build-number]
#   SIGN_IDENTITY="Developer ID Application: ..." ./build.sh   # sign for distribution
#   (default is ad-hoc signing, fine for running locally)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-1.0.0}"
BUILD="${2:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/Axis Discovery.app"

[[ -f Resources/AppIcon.icns ]] || swift scripts/make-icon.swift

echo "==> Building universal release binary"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/AxisDiscovery"

echo "==> Assembling $APP ($VERSION, build $BUILD)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AxisDiscovery"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing ($SIGN_IDENTITY)"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"

ZIP="build/AxisDiscovery-$VERSION-$BUILD-Universal.zip"
rm -f "$ZIP"

# Notarize when a notarytool keychain profile is given (requires a Developer ID signature).
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  [[ "$SIGN_IDENTITY" == Developer\ ID\ Application* ]] || { echo "NOTARY_PROFILE needs a Developer ID Application SIGN_IDENTITY" >&2; exit 1; }
  echo "==> Notarizing (profile: $NOTARY_PROFILE)"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose "$APP"
  rm -f "$ZIP"
fi

ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "==> Done: $APP"
