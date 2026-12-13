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
# LC_RPATH lives in the Mach-O header, not necessarily in strings output.
swift_lib="$(dirname "$(xcrun --find swiftc)")/../lib"
swift_lib="$(cd "$swift_lib" && pwd -P)"
[[ "$swift_lib" == /*.xctoolchain/usr/lib ]] || { echo "无法确认编译工具链" >&2; exit 1; }
release_rpaths() {
  LC_ALL=C otool -l "$1" | LC_ALL=C awk '
    $1=="cmd" && $2=="LC_RPATH" { seen=1; next }
    seen && $1=="path" { sub(/^[[:space:]]*path /,""); sub(/ \(offset [0-9]+\)$/,""); print; seen=0 }
    END { if (seen) exit 1 }'
}
check_runtime() {
  local entry="$1" paths route suffix
  paths=$(release_rpaths "$entry")
  while IFS= read -r route; do
    [[ "$route" == "$swift_lib/"* ]] || continue
    suffix="${route#"$swift_lib/"}"
    [[ "$suffix" =~ ^swift(-[0-9]+\.[0-9]+)?/macosx$ ]] || { echo "未识别的工具链路径" >&2; exit 1; }
    # Do not remove a loader fallback when a linked dependency could use it.
    LC_ALL=C otool -L "$entry" | LC_ALL=C awk '
      NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// { bad=1 }
      END { if (bad || NR < 2) { print "动态库依赖需要复核" > "/dev/stderr"; exit 1 } }'
    install_name_tool -delete_rpath "$route" "$entry"
  done <<< "$paths"
  paths=$(release_rpaths "$entry")
  [[ "$paths" != *"$swift_lib/"* && "$paths" != *"/Volumes/"* && "$paths" != *"/Users/"* ]] || {
    echo "运行路径包含本机目录" >&2; exit 1;
  }
}

for tool in Qingo qingo-mcp; do
  entry="$OUT/小清.app/Contents/MacOS/$tool"
  [[ -x "$entry" && ! -L "$entry" ]] || { echo "发布程序缺失：$tool" >&2; exit 1; }
  strip -S -x "$entry"
  check_runtime "$entry"
  # Permit only the standard macOS locations and the generic mount prefix.
  LC_ALL=C strings -a "$entry" | LC_ALL=C awk '
    { gsub("/System/Volumes/Data/", ""); }
    /^\/Users\/Shared$/ || /^\/Volumes\/$/ { next }
    /\/Users\/|\/Volumes\/|Coding Project/ { bad=1 }
    END { if (bad) { print "发布程序包含本机路径" > "/dev/stderr"; exit 1 } }'
done
"$HOME/Coding/tools/mac-app-workflow/release-sign.sh" "$OUT/小清.app" io.github.chenmozhe008.qingo \
  --nested Contents/MacOS/qingo-mcp:qingo-mcp
codesign --verify --strict "$OUT/小清.app/Contents/MacOS/qingo-mcp"
codesign --verify --deep --strict "$OUT/小清.app"

ditto -c -k --sequesterRsrc --keepParent "$OUT/小清.app" "$OUT/Qingo-$VERSION.zip"
echo "$OUT/Qingo-$VERSION.zip"
