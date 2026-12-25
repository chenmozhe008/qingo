#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="小清"
EXECUTABLE_NAME="Qingo"
BUNDLE_ID="io.github.chenmozhe008.qingo"
MIN_SYSTEM_VERSION="14.0"
APP_VERSION="1.26.21"
# 默认生成开发版；正式包必须明确指定，并从版本标签对应的干净源码构建。
DEV_BUILD=1
if [[ "${QINGO_RELEASE_BUILD:-0}" == "1" ]]; then
  if [[ -n "$(git status --porcelain 2>/dev/null)" ]] || ! git rev-parse -q --verify "refs/tags/v${APP_VERSION}^{commit}" >/dev/null \
     || [[ "$(git rev-parse HEAD)" != "$(git rev-parse "v${APP_VERSION}^{commit}")" ]]; then
    echo "正式打包需要干净的工作区，以及指向当前提交的 v${APP_VERSION} 标签。" >&2
    exit 1
  fi
  DEV_BUILD=0
fi
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-Apple Development}"
# Without that certificate (e.g. a fresh clone), fall back to ad-hoc signing so the build still runs locally.
if [[ "$CODESIGN_IDENTITY" != "-" ]] && ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$CODESIGN_IDENTITY"; then
  CODESIGN_IDENTITY="-"
fi
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
APP_MACOS="$APP_BUNDLE/Contents/MacOS"
APP_BINARY="$APP_MACOS/$EXECUTABLE_NAME"

cd "$ROOT_DIR"
if [[ -f "$HOME/Coding/tools/mac-app-workflow/require-xcode.sh" ]]; then
  source "$HOME/Coding/tools/mac-app-workflow/require-xcode.sh"
fi
# Release build: the debug build is several times slower and made long lists stutter while scrolling.
swift build -c release -j 2
BIN_DIR="$(swift build -c release --show-bin-path)"
BUILD_BINARY="$BIN_DIR/$EXECUTABLE_NAME"
MCP_BINARY="$BIN_DIR/qingo-mcp"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
if [[ -f "$MCP_BINARY" ]]; then
  cp "$MCP_BINARY" "$APP_MACOS/qingo-mcp"
  chmod +x "$APP_MACOS/qingo-mcp"
fi
if [[ ! -f "$ROOT_DIR/Resources/AppIcon.icns" || "$ROOT_DIR/Resources/AppIcon-source.png" -nt "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  "$ROOT_DIR/script/build_icon.sh"
fi
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/AppIcon-source.png" "$APP_BUNDLE/Contents/Resources/AppIcon-source.png"
cp "$ROOT_DIR/CHANGELOG.md" "$APP_BUNDLE/Contents/Resources/CHANGELOG.md"
# Low-space check, registered by the app through SMAppService (see SpaceAlert.swift): every 30 minutes and at login.
mkdir -p "$APP_BUNDLE/Contents/Library/LaunchAgents"
cat >"$APP_BUNDLE/Contents/Library/LaunchAgents/$BUNDLE_ID.space-check.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$BUNDLE_ID.space-check</string>
  <key>BundleProgram</key><string>Contents/MacOS/$EXECUTABLE_NAME</string>
  <key>ProgramArguments</key><array><string>$EXECUTABLE_NAME</string><string>--check-space</string></array>
  <key>AssociatedBundleIdentifiers</key><string>$BUNDLE_ID</string>
  <key>StartInterval</key><integer>1800</integer>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLIST
BUILD_NUMBER="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"

cat >"$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$EXECUTABLE_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>QGDevBuild</key><string>$DEV_BUILD</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>NSHumanReadableCopyright</key><string>小清 Qingo，作者 @沉默者之二，MIT 开源</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSDownloadsFolderUsageDescription</key><string>小清需要访问「下载」文件夹以识别旧安装包和大文件，不会自动删除任何个人文件。</string>
  <key>NSDesktopFolderUsageDescription</key><string>小清仅在扫描空间占用时读取「桌面」文件大小，不会未经确认修改任何文件。</string>
  <key>NSDocumentsFolderUsageDescription</key><string>小清仅在扫描空间占用时读取「文稿」文件大小，不会未经确认修改任何文件。</string>
  <key>NSRemovableVolumesUsageDescription</key><string>小清仅在你选择扫描外接磁盘时读取其空间占用。</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key><array><string>qingo</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Always prefer the machine's unified release-sign.sh certificate (same as Shandian & install-dev.sh)
# so dist/小清.app and ~/Applications/小清.app share the exact same TCC identity and never fight over permissions.
RELEASE_SIGN="$HOME/Coding/tools/mac-app-workflow/release-sign.sh"
if [[ -x "$RELEASE_SIGN" ]]; then
  if [[ -f "$APP_MACOS/qingo-mcp" ]]; then
    "$RELEASE_SIGN" "$APP_BUNDLE" "$BUNDLE_ID" --nested "Contents/MacOS/qingo-mcp:qingo-mcp" >/dev/null
  else
    "$RELEASE_SIGN" "$APP_BUNDLE" "$BUNDLE_ID" >/dev/null
  fi
elif [[ "$CODESIGN_IDENTITY" != "-" ]]; then
  TEAM_OU="$(security find-certificate -c "$CODESIGN_IDENTITY" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU=\([^,/]*\).*/\1/p' | head -n 1 || true)"
  if [[ -n "$TEAM_OU" ]]; then
    REQ="designated => identifier \"$BUNDLE_ID\" and certificate leaf[subject.OU] = \"$TEAM_OU\""
    codesign --force --sign "$CODESIGN_IDENTITY" --identifier "$BUNDLE_ID" -r="$REQ" --timestamp=none "$APP_BUNDLE"
  else
    codesign --force --sign "$CODESIGN_IDENTITY" --identifier "$BUNDLE_ID" --timestamp=none "$APP_BUNDLE"
  fi
else
  codesign --force --sign "-" --identifier "$BUNDLE_ID" --timestamp=none "$APP_BUNDLE"
fi
codesign --verify --strict "$APP_BUNDLE"

open_app() {
  pkill -x "$EXECUTABLE_NAME" >/dev/null 2>&1 || true
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  --package|package) ;;
  --install-dev) [[ "$DEV_BUILD" == 1 ]] || { echo "只能安装开发构建。" >&2; exit 1; }; "$HOME/Coding/tools/mac-app-workflow/install-dev.sh" qingo "$APP_BUNDLE" ;;
  run) open_app ;;
  --debug|debug) lldb -- "$APP_BINARY" ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    pgrep -x "$EXECUTABLE_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--package|--install-dev|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
