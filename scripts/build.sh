#!/bin/bash
# Usage: scripts/build.sh [build|test] [Debug|Release]
# Generates the Xcode project and builds/tests with an Xcode that ships a macOS 27+ SDK.
set -euo pipefail
cd "$(dirname "$0")/.."

ACTION="${1:-build}"
CONFIG="${2:-Debug}"

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  for xcode in /Applications/Xcode.app /Applications/Xcode-beta.app; do
    if ls "$xcode/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs" 2>/dev/null | grep -Eq "MacOSX(2[7-9]|[3-9][0-9])"; then
      export DEVELOPER_DIR="$xcode/Contents/Developer"
      break
    fi
  done
fi
: "${DEVELOPER_DIR:?No Xcode with a macOS 27+ SDK found}"

# Keep build products out of ~/Documents: test runners there block on a TCC folder-access prompt.
# One directory per Xcode build: prebuilt swift-syntax modules are tied to the toolchain that fetched them.
XCODE_BUILD="$(xcodebuild -version | awk '/Build version/ {print $3}')"
DERIVED_DATA="${BANANA_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/Banana-build-$XCODE_BUILD}"
echo "DerivedData: $DERIVED_DATA" >&2

xcodegen generate --quiet
# Web resources are copied in by script phases; drop the old products so they are always re-sealed and re-signed.
rm -rf "$DERIVED_DATA/Build/Products/$CONFIG/BananaSafariExtension.appex" "$DERIVED_DATA/Build/Products/$CONFIG/Banana.app"
xcodebuild -project Banana.xcodeproj -scheme Banana -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED_DATA" -destination 'platform=macOS,arch=arm64' \
  -skipMacroValidation -skipPackagePluginValidation "$ACTION" "${@:3}"

# Build products would each show up as one more "Banana Intelligence" in Safari's extension list: unregister them.
PRODUCT="$DERIVED_DATA/Build/Products/$CONFIG/Banana.app"
if [[ -d "$PRODUCT" ]]; then
  pluginkit -r "$PRODUCT/Contents/PlugIns/BananaSafariExtension.appex" 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PRODUCT" 2>/dev/null || true
fi
