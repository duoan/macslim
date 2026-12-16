#!/bin/bash
# 编译 MacSlim，组装成 .app 并签名。
#   本机：scripts/build-app.sh            → 装到 /Applications/MacSlim.app
#   只编译不安装：MACSLIM_NO_INSTALL=1
#   发布（CI 用）：VERSION=1.2.0 ARCHS="arm64 x86_64" SIGN_IDENTITY=<证书名> SIGN_KEYCHAIN=<钥匙串> MACSLIM_NO_INSTALL=1
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="MacSlim"
BUNDLE_ID="io.github.duoan.MacSlim"
APP="build/$NAME.app"
VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
ARCH_FLAGS=()
for a in ${ARCHS:-arm64}; do ARCH_FLAGS+=(--arch "$a"); done

swift build -c release "${ARCH_FLAGS[@]}" --product DeepClean
swift build -c release "${ARCH_FLAGS[@]}" --product macslim
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN_DIR/DeepClean" "$APP/Contents/MacOS/$NAME"
# 命令行工具：Homebrew 把它链接成 macslim；直接下载的用户可以自己链接到 PATH 里
cp "$BIN_DIR/macslim" "$APP/Contents/Helpers/macslim"
cp scripts/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 界面文字：中文原文 + 英文翻译（改了界面文字先跑 scripts/extract-strings.sh，再补 Localization/en.json）
python3 scripts/apply-translations.py
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
# Finder 和菜单栏里的名字：中文系统叫"Mac瘦身"，其他叫 MacSlim
mkdir -p "$APP/Contents/Resources/zh-Hans.lproj" "$APP/Contents/Resources/en.lproj"
printf '"CFBundleName" = "Mac瘦身";\n"CFBundleDisplayName" = "Mac瘦身";\n' > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
printf '"CFBundleName" = "MacSlim";\n"CFBundleDisplayName" = "MacSlim";\n' > "$APP/Contents/Resources/en.lproj/InfoPlist.strings"

# 签名：指定的证书 > 本机自签名证书 > ad-hoc。证书固定，更新后"完全磁盘访问权限"不用重新授权。
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    for candidate in "MacSlim Local Signing" "Deep Clean Local Signing"; do
        if security find-identity -p codesigning 2>/dev/null | grep -q "\"$candidate\""; then IDENTITY="$candidate"; break; fi
    done
fi
if [ -z "$IDENTITY" ]; then
    echo "警告：使用 ad-hoc 签名，每次重新编译后需要重新授予完全磁盘访问权限"
    IDENTITY="-"
fi
KEYCHAIN_ARGS=()
[ -n "${SIGN_KEYCHAIN:-}" ] && KEYCHAIN_ARGS=(--keychain "$SIGN_KEYCHAIN")
# 先签里面的命令行工具，再签整个应用
codesign --force --sign "$IDENTITY" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --identifier "$BUNDLE_ID.cli" "$APP/Contents/Helpers/macslim"
codesign --force --sign "$IDENTITY" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"
echo "$NAME $VERSION ($BUILD_NUMBER) → ${APP}，签名：$IDENTITY"

if [ "${MACSLIM_NO_INSTALL:-${DEEPCLEAN_NO_INSTALL:-}}" = 1 ]; then
    exit 0
fi
ditto "$APP" "/Applications/$NAME.app"
echo "已安装到 /Applications/$NAME.app"
