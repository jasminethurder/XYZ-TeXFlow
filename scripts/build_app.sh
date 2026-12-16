#!/bin/bash
# 构建 XYZ TeXFlow.app：./scripts/build_app.sh [release|debug]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
echo "▸ swift build -c $CONFIG"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/XYZ TeXFlow.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zh-Hans.lproj"
cp "$BIN/TeXFlow" "$APP/Contents/MacOS/TeXFlow"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf '"CFBundleDisplayName" = "XYZ TeXFlow";\n"CFBundleName" = "XYZ TeXFlow";\n' > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 本地使用的临时签名（不需要开发者账号）
codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "✓ 已生成 $APP"
