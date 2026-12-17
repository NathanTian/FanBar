#!/bin/bash
# 编译并打包出 FanBar.app（后台服务和安装脚本都在里面）。用法: scripts/build.sh [输出目录]
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-dist}"
APP="$OUT/FanBar.app/Contents"
swift build -c release
BIN=$(swift build -c release --show-bin-path)
rm -rf "$OUT/FanBar.app"
mkdir -p "$APP/MacOS" "$APP/Resources"
cp "$BIN/FanBar" "$BIN/fancontrold" "$APP/MacOS/"
cp scripts/install.sh scripts/uninstall.sh scripts/service.sh LICENSE assets/FanBar.icns "$APP/Resources/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.nathan.fanbar</string>
  <key>CFBundleName</key><string>FanBar</string>
  <key>CFBundleExecutable</key><string>FanBar</string>
  <key>CFBundleIconFile</key><string>FanBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>0.3</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - --options runtime --identifier com.nathan.fancontrold "$APP/MacOS/fancontrold"
codesign --force --sign - --options runtime "$OUT/FanBar.app"
codesign --verify --strict --deep "$OUT/FanBar.app"
echo "完成: $OUT/FanBar.app"
