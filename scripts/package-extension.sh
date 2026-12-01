#!/bin/bash
# Usage: scripts/package-extension.sh chrome|safari <output-dir>
#        scripts/package-extension.sh zip            (writes dist/BananaIntelligence-chrome-<version>.zip)
# Assembles the shared WebExtension sources with the browser-specific manifest. No bundler involved.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/WebExtension"

assemble() {
  local browser="$1" out="$2"
  mkdir -p "$out"
  rsync -a --delete --exclude 'tests/' --exclude 'manifest.*.json' --exclude '.DS_Store' "$SRC/" "$out/"
  cp "$SRC/manifest.$browser.json" "$out/manifest.json"
}

case "${1:-}" in
  chrome | safari)
    assemble "$1" "${2:?output directory required}"
    ;;
  zip)
    version="$(/usr/bin/python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "$SRC/manifest.chrome.json")"
    stage="$ROOT/build/extension/chrome"
    assemble chrome "$stage"
    mkdir -p "$ROOT/dist"
    archive="$ROOT/dist/BananaIntelligence-chrome-$version.zip"
    rm -f "$archive"
    (cd "$stage" && zip -qr "$archive" .)
    echo "$archive"
    ;;
  *)
    echo "usage: $0 chrome|safari <output-dir> | zip" >&2
    exit 2
    ;;
esac
