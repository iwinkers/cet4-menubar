#!/bin/bash
set -e
cd "$(dirname "$0")"

# 本机若装了 Xcode 但未同意协议，固定用命令行工具链编译
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"

APP="build/四级单词.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "编译中…"
swiftc -O -swift-version 5 \
  -target arm64-apple-macos13.0 \
  -framework Cocoa -framework AVFoundation -framework WebKit \
  Sources/main.swift \
  -o "$APP/Contents/MacOS/CET4MenuBar"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/words.json "$APP/Contents/Resources/words.json"
if [ -f Resources/Assets.car ]; then cp Resources/Assets.car "$APP/Contents/Resources/Assets.car"; fi
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
for variant in Dark Light; do
  if [ -f "Resources/AppIcon${variant}.icns" ]; then cp "Resources/AppIcon${variant}.icns" "$APP/Contents/Resources/AppIcon${variant}.icns"; fi
done

codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "完成: $APP"
du -sh "$APP"