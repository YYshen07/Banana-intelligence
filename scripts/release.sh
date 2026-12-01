#!/bin/bash
# Usage: scripts/release.sh
# Builds the Developer ID signed Release app and packages dist/BananaIntelligence-<version>.dmg plus the Chrome zip.
# Notarizes and staples when NOTARY_PROFILE names a `notarytool store-credentials` keychain profile.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' project.yml)"
IDENTITY="Developer ID Application"
DMG="dist/BananaIntelligence-$VERSION.dmg"

export BANANA_DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/Banana-release"
mkdir -p build
scripts/build.sh build Release > build/release-build.log 2>&1 || { tail -30 build/release-build.log; exit 1; }
APP="$BANANA_DERIVED_DATA/Build/Products/Release/Banana.app"
codesign --verify --deep --strict "$APP"
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "error: Release app carries get-task-allow" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Banana.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "Banana Intelligence" -srcfolder "$STAGE" -fs APFS -format ULFO "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl -a -t open --context context:primary-signature -v "$DMG"
else
  echo "warning: NOTARY_PROFILE not set, the dmg is NOT notarized (Gatekeeper will block it on other Macs)" >&2
fi

scripts/package-extension.sh zip
ls -lh "$DMG" dist/BananaIntelligence-chrome-"$VERSION".zip
