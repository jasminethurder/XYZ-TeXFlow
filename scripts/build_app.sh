#!/bin/bash
# 构建 XYZ TeXFlow.app：
#   ./scripts/build_app.sh             release，本机架构
#   ./scripts/build_app.sh debug       debug
#   ./scripts/build_app.sh universal   release，同时包含 Apple 芯片与 Intel（发布用）
set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-release}"
if [ "$MODE" = "universal" ]; then
    # 每个架构用单独的构建目录，免得两次编译的产物互相覆盖
    for arch in arm64 x86_64; do
        echo "▸ swift build -c release（$arch）"
        swift build -c release --product TeXFlow --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch"
    done
    ARM_BIN="$(swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/arm64 --show-bin-path)"
    X86_BIN="$(swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/x86_64 --show-bin-path)"
else
    echo "▸ swift build -c $MODE"
    swift build -c "$MODE"
    BIN="$(swift build -c "$MODE" --show-bin-path)"
fi

APP="build/XYZ TeXFlow.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zh-Hans.lproj"
if [ "$MODE" = "universal" ]; then
    lipo -create "$ARM_BIN/TeXFlow" "$X86_BIN/TeXFlow" -output "$APP/Contents/MacOS/TeXFlow"
else
    cp "$BIN/TeXFlow" "$APP/Contents/MacOS/TeXFlow"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf '"CFBundleDisplayName" = "XYZ TeXFlow";\n"CFBundleName" = "XYZ TeXFlow";\n' > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 本地使用的临时签名（不需要开发者账号）
codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "✓ 已生成 $APP"
