#!/bin/bash
# 造一个小号的假家目录，用来在应用里安全地测试清理流程：
#   DEEPCLEAN_HOME=<目录> "/Applications/Deep Clean.app/Contents/MacOS/DeepClean"
set -euo pipefail
ROOT="${1:?用法：make-fixture-home.sh <新目录>（目录必须不存在，或者是这个脚本以前造的）}"
MARKER=".deepclean-fixture"
# 只重建自己造过的目录：目录已经存在、又没有标记文件，就拒绝（防止把桌面之类的真实文件夹整个删掉）。
if [ -e "$ROOT" ] && [ ! -e "$ROOT/$MARKER" ]; then
    echo "拒绝：$ROOT 已经存在，而且不是这个脚本造的测试目录。请换一个不存在的路径。" >&2
    exit 1
fi
rm -rf "$ROOT"
mkdir -p "$ROOT"
cd "$ROOT"
touch "$MARKER"

blob() { mkdir -p "$(dirname "$1")"; head -c "${2:-40000}" /dev/urandom > "$1"; }

CHROME="Library/Application Support/Google/Chrome"
for profile in "Default" "Profile 1"; do
    blob "$CHROME/$profile/Cache/Cache_Data/data_1"
    blob "$CHROME/$profile/Service Worker/CacheStorage/abc/1" 80000
    blob "$CHROME/$profile/Cookies" 20000
    blob "$CHROME/$profile/History" 20000
done
blob "$CHROME/OptGuideOnDeviceModel/weights.bin" 120000
# Chrome 的设置：端侧 AI 开着（"系统数据"页的一键关闭会把它改成 false）
printf '%s' '{"browser":{"enabled_labs_experiments":[]},"optimization_guide":{"on_device_foundational_model_user_settings":true}}' > "$CHROME/Local State"

JB="JetBrains"
for v in PyCharm2025.2 PyCharm2026.2 PyCharm2026.3; do
    blob "Library/Application Support/$JB/$v/options/ide.xml" 30000
done
for v in PyCharm2026.2 PyCharm2026.3; do
    blob "Library/Caches/$JB/$v/index/data" 60000
    blob "Library/Logs/$JB/$v/idea.log" 10000
done

blob "Library/Application Support/LarkShell/update/update.noindex/Lark.zip" 90000
blob "Library/Application Support/LarkShell/sdk_storage/chat.db" 50000
blob "Library/Caches/com.microsoft.VSCode.ShipIt/update.zip" 70000
blob "Library/Caches/com.apple.helpd/index" 20000
blob "Library/Logs/foo/foo.log" 15000
blob "Downloads/old.dmg" 50000
touch -t "$(date -v-30d +%Y%m%d%H%M)" "Downloads/old.dmg"
blob "Documents/big.bin" 2000000
blob "Library/Application Support/com.foo.Foo/state.db" 25000
blob "Library/Preferences/com.foo.Foo.plist" 2000

mkdir -p "Applications/Foo.app/Contents/MacOS"
cat > "Applications/Foo.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.foo.Foo</string>
<key>CFBundleName</key><string>Foo</string>
</dict></plist>
PLIST
blob "Applications/Foo.app/Contents/MacOS/Foo" 30000
blob "Library/Caches/com.foo.Foo/cache.db" 20000

mkdir -p .Trash
echo "假家目录已就绪：$ROOT"
