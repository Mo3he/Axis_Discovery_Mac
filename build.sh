#!/usr/bin/env bash
# Builds a universal (arm64 + x86_64) "Axis Discovery.app" into ./build and packages it as a DMG.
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

DMG="build/AxisDiscovery-$VERSION.dmg"
NOTARIZE=false
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  [[ "$SIGN_IDENTITY" == Developer\ ID\ Application* ]] || { echo "NOTARY_PROFILE needs a Developer ID Application SIGN_IDENTITY" >&2; exit 1; }
  NOTARIZE=true
fi

notarize() {
  echo "==> Notarizing $1 (profile: $NOTARY_PROFILE)"
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

# Staple the app itself so it still verifies offline after being copied out of the DMG.
if $NOTARIZE; then
  ZIP="build/notarize-tmp.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
fi

echo "==> Creating $DMG"
STAGE="build/dmg-stage"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Axis Discovery" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if $NOTARIZE; then
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

echo "==> Done: $DMG"
