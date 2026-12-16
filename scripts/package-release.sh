#!/bin/bash
# 把 build/MacSlim.app 打成发布用的 zip，打印 sha256（Homebrew 的 cask 要用）。
#   VERSION=1.2.0 scripts/package-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VERSION:?要设 VERSION}"
ZIP="build/MacSlim-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "build/MacSlim.app" "$ZIP"
shasum -a 256 "$ZIP" | awk '{print $1}' > "$ZIP.sha256"
echo "$ZIP  sha256=$(cat "$ZIP.sha256")"
