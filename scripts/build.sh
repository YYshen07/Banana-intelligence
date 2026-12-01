#!/bin/bash
# Usage: scripts/build.sh [build|test] [Debug|Release]
# Generates the Xcode project and builds/tests with an Xcode that ships the macOS 27.3 SDK.
set -euo pipefail
cd "$(dirname "$0")/.."

ACTION="${1:-build}"
CONFIG="${2:-Debug}"

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  for xcode in /Applications/Xcode.app /Applications/Xcode-beta.app; do
    if ls "$xcode/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs" 2>/dev/null | grep -q "MacOSX27\.[3-9]"; then
      export DEVELOPER_DIR="$xcode/Contents/Developer"
      break
    fi
  done
fi
: "${DEVELOPER_DIR:?No Xcode with the macOS 27.3+ SDK found}"

# Keep build products out of ~/Documents: test runners there block on a TCC folder-access prompt.
# One directory per Xcode build: prebuilt swift-syntax modules are tied to the toolchain that fetched them.
XCODE_BUILD="$(xcodebuild -version | awk '/Build version/ {print $3}')"
DERIVED_DATA="${BANANA_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/Banana-build-$XCODE_BUILD}"
echo "DerivedData: $DERIVED_DATA" >&2

xcodegen generate --quiet
# The appex gets its web resources from a script phase; drop the old product so it is always re-sealed and re-signed.
rm -rf "$DERIVED_DATA/Build/Products/$CONFIG/BananaSafariExtension.appex" "$DERIVED_DATA/Build/Products/$CONFIG/Banana.app/Contents/PlugIns"
xcodebuild -project Banana.xcodeproj -scheme Banana -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED_DATA" -destination 'platform=macOS,arch=arm64' \
  -skipMacroValidation -skipPackagePluginValidation "$ACTION" "${@:3}"
