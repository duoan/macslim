#!/bin/bash
# 造一个"看起来像真实 Mac"的演示家目录，用来拍 README 截图：
#   scripts/make-demo-home.sh /tmp/macslim-demo
#   open -n build/MacSlim.app --env DEEPCLEAN_HOME=/tmp/macslim-demo --args -AppleLanguages "(en)"
# 大文件都是 APFS 克隆（cp -c）：界面上显示几十 GB，实际只占约 350 MB 磁盘。
# 演示用的应用（应用卸载页）从本机 /Applications 里复制图标和 Info.plist，本机没装的就跳过（PyCharm 例外，见下面）。
set -euo pipefail
ROOT="${1:?用法：make-demo-home.sh <新目录>}"
MARKER="Library/.macslim-demo"   # 应用看到它就知道是演示（界面上不提"测试家目录"）
if [ -e "$ROOT" ] && [ ! -e "$ROOT/$MARKER" ]; then
    echo "拒绝：$ROOT 已经存在，而且不是这个脚本造的演示目录。" >&2
    exit 1
fi
BASES="$ROOT.bases"
rm -rf "$ROOT" "$BASES"
mkdir -p "$ROOT/Library" "$BASES"
touch "$ROOT/$MARKER"
cd "$ROOT"

# 克隆用的底稿（只有这些真正占磁盘）
for kb in 256 1024 4096 16384 65536 262144 1048576; do
    head -c $((kb * 1024)) /dev/urandom > "$BASES/$kb"
done

# fill <目录> <MB>：用大块（4 MB 起）凑出这么大
fill() {
    local dir="$1" left=$(( $2 * 1024 )) i=0
    mkdir -p "$dir"
    for kb in 262144 65536 16384 4096 1024; do
        while [ "$left" -ge "$kb" ]; do
            cp -c "$BASES/$kb" "$dir/data_$(printf %03d $i)"
            left=$(( left - kb )); i=$(( i + 1 ))
        done
    done
}
# fill_small <目录> <MB>：用 256 KB 的小文件凑（node_modules 这类，不会混进"大文件"页）
fill_small() {
    local dir="$1" n=$(( $2 * 4 )) i=0
    while [ "$i" -lt "$n" ]; do
        mkdir -p "$dir/pkg-$(( i / 40 ))"
        cp -c "$BASES/256" "$dir/pkg-$(( i / 40 ))/index-$i.js"
        i=$(( i + 1 ))
    done
}
# one <文件> <MB>：一个整文件（MB 必须是 1/4/16/64/256/1024）
one() { mkdir -p "$(dirname "$1")"; cp -c "$BASES/$(( $2 * 1024 ))" "$1"; }
ago() { date -v-"$1"d +%Y%m%d%H%M; }
age() { find "$1" -exec touch -h -t "$(ago "$2")" {} +; }
quarantine() { xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" "$1"; }

# 完全磁盘访问权限的探测点（有它们，演示里就是"已授权"）
mkdir -p Library/Safari Library/Mail Library/Messages Library/Preferences Desktop Documents Pictures Music .Trash

# ── 浏览器 ───────────────────────────────────────────────
CHROME="Library/Application Support/Google/Chrome"
fill "$CHROME/Default/Cache/Cache_Data" 1100
fill "$CHROME/Default/Code Cache/js" 340
fill "$CHROME/Default/Service Worker/CacheStorage/7f3a" 620
fill "$CHROME/Profile 1/Cache/Cache_Data" 280
fill "$CHROME/OptGuideOnDeviceModel/2025.8.8.1141" 4000
printf '%s' '{"optimization_guide":{"on_device_foundational_model_user_settings":true}}' > "$CHROME/Local State"
one "$CHROME/Default/History" 16
one "$CHROME/Default/Cookies" 4

# ── Xcode 和开发工具 ─────────────────────────────────────
fill "Library/Developer/Xcode/DerivedData/MyApp-bxkqzrwgvlqhdtaqfmyjzdnnqcbn" 3200
fill "Library/Developer/Xcode/DerivedData/WeatherKit-fhjdkslaqowieurytgbnvmcx" 2100
fill "Library/Developer/Xcode/DerivedData/Playground-aqwsderftgyhujikolpmnbvc" 1500
fill "Library/Developer/Xcode/iOS DeviceSupport/iPhone15,2 17.5 (21F90)" 3000
fill "Library/Developer/Xcode/iOS DeviceSupport/iPhone16,1 18.2 (22C152)" 3200
fill "Library/Developer/Xcode/Archives/2025-06-01/MyApp 2025-06-01 10.12.xcarchive" 420
fill "Library/Developer/CoreSimulator/Caches/dyld" 900
fill .npm/_cacache 1300
fill .gradle/caches 2100
fill .cargo/registry/cache 900
fill .m2/repository 1200
fill .cache/uv 600
fill Library/Caches/go-build 700
fill Library/Caches/CocoaPods 500
fill Library/Caches/ms-playwright 650
fill Library/Caches/Yarn 400
fill Library/Caches/pip 300
fill Library/Caches/Homebrew/downloads 900

# Claude Code：用的是 2.1.341，2.1.19 是旧版本
fill .local/share/claude/versions/2.1.19 180
fill .local/share/claude/versions/2.1.341 180
mkdir -p .local/bin && ln -s ../share/claude/versions/2.1.341 .local/bin/claude

# JetBrains：2026.3 在用，更早的是旧版本
fill "Library/Application Support/JetBrains/PyCharm2025.2" 600
fill "Library/Application Support/JetBrains/PyCharm2026.2" 300
fill "Library/Caches/JetBrains/PyCharm2026.2" 2400
fill "Library/Logs/JetBrains/PyCharm2026.2" 60
fill "Library/Application Support/JetBrains/PyCharm2026.3" 400
fill "Library/Caches/JetBrains/PyCharm2026.3" 1800
# IDE 自己的代码修改记录（Local History）放在缓存文件夹里，但没有别的备份：哪个版本的都永远不碰
fill "Library/Caches/JetBrains/PyCharm2026.3/LocalHistory" 40
fill "Library/Caches/JetBrains/PyCharm2026.2/LocalHistory" 20
fill "Library/Caches/Google/AndroidStudio2025.1/LocalHistory" 20
fill "Library/Caches/Google/AndroidStudio2025.1/caches" 300

# ── 应用缓存、更新包 ─────────────────────────────────────
fill "Library/Application Support/LarkShell/update/update.noindex" 2400
fill "Library/Caches/com.microsoft.VSCode.ShipIt" 180
fill "Library/Application Support/Code/CachedData" 520
fill "Library/Application Support/Code/Cache/Cache_Data" 210
fill "Library/Application Support/obsidian/Cache/Cache_Data" 160
fill "Library/Caches/com.spotify.client/Data" 1200
fill "Library/Caches/com.tinyspeck.slackmacgap" 300
fill "Library/Containers/com.apple.mail/Data/Library/Mail Downloads" 120
one "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache/episode-1.mp3" 64
one "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Library/Cache/episode-2.mp3" 64
fill "Library/Mail/V10/6F1C2A4E-ICLOUD/INBOX.mbox" 1200
fill "Library/Messages/Attachments/3f" 900
fill "Library/Messages/Attachments/a1" 700
fill "Library/Messages/Caches/Previews" 60
touch Library/Messages/chat.db
fill "Music/Music/Media.localized/Apple Music/Taylor Swift" 400
one "Library/iTunes/iPhone Software Updates/iPhone17,1_26.1_Restore.ipsw" 1024
fill "Library/Application Support/MobileSync/Backup/00008110-001A2B3C4D5E" 600
fill Library/Logs/DiagnosticReports 90

# ── 已经卸载的应用留下的 ─────────────────────────────────
fill "Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support" 2100
fill "Library/Application Support/Zed/db" 570
touch Library/Preferences/dev.zed.Zed.plist
fill "Library/Application Support/Arc/User Data" 900
fill "Library/Application Support/Spotify/PersistentCache" 800
fill "Library/Application Support/discord/Cache" 400
fill "Library/Application Support/Slack/Service Worker" 650
fill .cursor/extensions 340   # Cursor 已经卸载，家目录里的隐藏文件夹还在
# 命令行工具的设置文件夹：里面有设置、登录信息和历史，就算找不到命令也只列出来、不打勾
fill .aider/caches 30; echo "model: sonnet" > .aider/.aider.conf.yml
mkdir -p .claude/agents; echo "# My rules" > .claude/CLAUDE.md; echo '{}' > .claude/settings.json

# ── 项目：依赖和编译产物 ─────────────────────────────────
# 空的 git 索引（版本 2、没有文件、全 0 校验和）：读不懂的索引 MacSlim 当成"都被 git 管着"，项目就不会列出来
proj() {
    mkdir -p "Projects/$1/.git"; echo "ref: refs/heads/main" > "Projects/$1/.git/HEAD"; touch "Projects/$1/README.md"
    { printf 'DIRC\000\000\000\002\000\000\000\000'; head -c 20 /dev/zero; } > "Projects/$1/.git/index"
}
proj weather-app;   echo '{"name":"weather-app"}' > Projects/weather-app/package.json
fill_small Projects/weather-app/node_modules 640
proj ml-experiments; touch Projects/ml-experiments/train.py
fill Projects/ml-experiments/.venv/lib 900; echo "home = /usr/bin" > Projects/ml-experiments/.venv/pyvenv.cfg
proj rust-cli;       touch Projects/rust-cli/Cargo.toml
fill_small Projects/rust-cli/target 1300; touch Projects/rust-cli/target/CACHEDIR.TAG
proj website;        echo '{"name":"website"}' > Projects/website/package.json
fill_small Projects/website/node_modules 420; fill Projects/website/.next 180
proj ios-app;        touch Projects/ios-app/Package.swift
fill Projects/ios-app/.build/debug 300; touch Projects/ios-app/.build/workspace-state.json

# ── 大文件和旧文件、下载的安装包 ─────────────────────────
one "Movies/Screen Recording 2025-03-02 at 10.14.22.mov" 1024
one "Movies/Family trip 4K.mp4" 1024
one "Documents/Archive/Photos backup 2023.zip" 1024
one "Documents/Archive/Thesis drafts.zip" 256
one "Desktop/Keynote demo.mov" 64
one "Downloads/ubuntu-24.04-desktop-arm64.iso" 1024
for f in Docker.dmg Figma.dmg Zoom.pkg; do
    case $f in Docker.dmg) one "Downloads/$f" 256 ;; Figma.dmg) one "Downloads/$f" 64 ;; *) one "Downloads/$f" 16 ;; esac
    quarantine "Downloads/$f"
done
# ── 应用（应用卸载页）：复制本机应用的图标和 Info.plist ──
# 测试家目录里"装没装"只看这里的 Applications（不问本机）。PyCharm 本机没装也造一个：
# 靠它的 product-info.json 认出 2026.3 是正在用的版本，更早的才是旧版本
PYCHARM="Applications/PyCharm.app/Contents"
mkdir -p "$PYCHARM/MacOS" "$PYCHARM/Resources"
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.jetbrains.pycharm" -c "Add :CFBundleName string PyCharm" \
    -c "Add :CFBundleExecutable string pycharm" -c "Add :CFBundleIconFile string pycharm.icns" "$PYCHARM/Info.plist" >/dev/null
printf '%s' '{"name":"PyCharm","dataDirectoryName":"PyCharm2026.3"}' > "$PYCHARM/Resources/product-info.json"
[ -e /Applications/PyCharm.app/Contents/Resources/pycharm.icns ] && cp /Applications/PyCharm.app/Contents/Resources/pycharm.icns "$PYCHARM/Resources/"
cp /usr/bin/true "$PYCHARM/MacOS/pycharm"
fill "$PYCHARM/Resources/assets" 900
for app in "Visual Studio Code" "Google Chrome" "Obsidian" "VLC" "OBS" "Zotero" "Rectangle" "Tailscale"; do
    src="/Applications/$app.app"
    [ -d "$src" ] || continue
    dst="Applications/$app.app/Contents"
    mkdir -p "$dst/MacOS" "$dst/Resources"
    cp "$src/Contents/Info.plist" "$dst/Info.plist"
    for res in "$src/Contents/Resources/"*.icns "$src/Contents/Resources/Assets.car"; do
        [ -e "$res" ] && cp "$res" "$dst/Resources/"
    done
    exe="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$dst/Info.plist" 2>/dev/null || echo "$app")"
    # 可执行文件要是真的程序，不然访达给它画一个"不能打开"的图标
    cp /usr/bin/true "$dst/MacOS/$exe"
    fill "$dst/Resources/assets" 320
done

# 除了正在做的两个项目，其他东西都是一两个月前的（"最近还在改"的不会默认勾选）
find . -path ./Projects/website -prune -o -path ./Projects/ios-app -prune -o -exec touch -h -t "$(ago 40)" {} +
age Projects/weather-app 92; age Projects/ml-experiments 47; age Projects/rust-cli 120
age Movies 240; age Documents/Archive 400; age Downloads 35; age "Movies/Family trip 4K.mp4" 20
one ".Trash/old-presentation.key" 64
fill ".Trash/node_modules" 120

echo "演示家目录已就绪：${ROOT}（底稿在 ${BASES}）"
