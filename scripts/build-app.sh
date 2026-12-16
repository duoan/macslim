#!/bin/bash
# 编译 Deep Clean，组装成 .app，签名后安装到 /Applications（DEEPCLEAN_NO_INSTALL=1 时只编译不安装）。
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="Deep Clean Local Signing"
APP="build/Deep Clean.app"

swift build -c release --arch arm64 --product DeepClean
BIN="$(swift build -c release --arch arm64 --product DeepClean --show-bin-path)/DeepClean"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DeepClean"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 界面文字：中文原文 + 英文翻译（改了界面文字先跑 scripts/extract-strings.sh，再补 Localization/en.json）
python3 scripts/apply-translations.py
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$APP/Contents/Resources"

if security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    codesign --force --sign "$IDENTITY" --identifier local.deepclean.app "$APP"
else
    echo "警告：使用 ad-hoc 签名，每次重新编译后需要重新授予完全磁盘访问权限"
    codesign --force --sign - --identifier local.deepclean.app "$APP"
fi

if [ "${DEEPCLEAN_NO_INSTALL:-}" = 1 ]; then
    echo "已编译到 $APP（没有安装）"
    exit 0
fi
ditto "$APP" "/Applications/Deep Clean.app"
echo "已安装到 /Applications/Deep Clean.app"
