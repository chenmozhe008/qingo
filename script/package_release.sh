#!/usr/bin/env bash
# Builds the downloadable release: signed with the shared fixed certificate (no personal name inside; permissions survive updates),
# debug symbols stripped (they carry the build machine's paths), zipped for GitHub Releases.
# Output: tmp/release/Qingo-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."

QINGO_RELEASE_BUILD=1 CODESIGN_IDENTITY=- ./script/build_and_run.sh --package
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" dist/小清.app/Contents/Info.plist)
OUT=tmp/release
rm -rf "$OUT" && mkdir -p "$OUT"
ditto dist/小清.app "$OUT/小清.app"
strip -S -x "$OUT/小清.app/Contents/MacOS/Qingo" 2>/dev/null
strip -S -x "$OUT/小清.app/Contents/MacOS/qingo-mcp" 2>/dev/null || true
"$HOME/Coding/tools/mac-app-workflow/release-sign.sh" "$OUT/小清.app" io.github.chenmozhe008.qingo

# Refuse to ship anything that names the build machine (/Users/Shared is a standard macOS directory).
if strings -a "$OUT/小清.app/Contents/MacOS/Qingo" | grep -E "/Users/|Coding Project" | grep -vE "^/Users/Shared(/|$)" >/dev/null; then
  echo "error: binary still contains local paths" >&2; exit 1
fi

ditto -c -k --sequesterRsrc --keepParent "$OUT/小清.app" "$OUT/Qingo-$VERSION.zip"
echo "$OUT/Qingo-$VERSION.zip"
