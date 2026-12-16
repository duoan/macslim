#!/bin/bash
# 从源码里抽出所有界面文字（Text("…")、Button("…")、tr("…") 等），同步到 Localization/Localizable.xcstrings。
# 中文是原文；英文翻译写在 xcstrings 里，build-app.sh 编译进应用。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/stringsdata
CATALOG=Localization/Localizable.xcstrings
rm -rf "$OUT" build/loc-scan
mkdir -p "$OUT"
swift build --scratch-path build/loc-scan --product DeepClean \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$PWD/$OUT" >/dev/null
if [ ! -f "$CATALOG" ]; then
    printf '{\n  "sourceLanguage" : "zh-Hans",\n  "strings" : {},\n  "version" : "1.0"\n}\n' > "$CATALOG"
fi
xcrun xcstringstool sync "$CATALOG" --stringsdata "$OUT"/*.stringsdata
echo "已同步：$(xcrun xcstringstool print "$CATALOG" 2>/dev/null | grep -c . || true) 条"
