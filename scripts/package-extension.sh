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
  # Safari decodes extension scripts with the system's legacy encoding (GBK on a Chinese system), which swallows
  # the quote after some CJK characters and breaks the whole file. Ship ASCII-only JavaScript instead.
  /usr/bin/python3 - "$out" <<'PY'
import pathlib, sys
for path in pathlib.Path(sys.argv[1]).rglob("*.js"):
    text = path.read_text(encoding="utf-8")
    units = text.encode("utf-16-be", "surrogatepass")
    escaped = "".join(
        chr(code) if code < 0x80 else "\\u%04x" % code
        for code in (int.from_bytes(units[i:i + 2], "big") for i in range(0, len(units), 2))
    )
    path.write_bytes(escaped.encode("ascii"))
PY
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
