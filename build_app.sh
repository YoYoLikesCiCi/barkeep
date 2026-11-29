#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
cd "$SCRIPT_DIR"

echo "==> [1/4] 生成应用图标 AppIcon.icns..."
mkdir -p Resources
swift scripts/generate_icon.swift Resources/AppIcon.icns

echo "==> [2/4] 编译 Release 原生二进制..."
swift build --disable-sandbox -c release

echo "==> [3/4] 组装 BarKeep.app 应用包..."
APP_BUNDLE="BarKeep.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp ".build/release/BarKeep" "$APP_BUNDLE/Contents/MacOS/BarKeep"
cp "Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
chmod +x "$APP_BUNDLE/Contents/MacOS/BarKeep"

echo "==> [4/4] 绑定 Bundle ID 进行本地签名..."
codesign --force --deep --identifier "io.github.yoyolikescici.barkeep" --sign - "$APP_BUNDLE"

echo "✅ 构建完成：$SCRIPT_DIR/$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
    echo "==> 安装到 /Applications/$APP_BUNDLE..."
    killall BarKeep 2>/dev/null || true
    rm -rf "/Applications/$APP_BUNDLE"
    cp -R "$APP_BUNDLE" "/Applications/$APP_BUNDLE"
    echo "✅ 已安装至 /Applications/$APP_BUNDLE"
fi
