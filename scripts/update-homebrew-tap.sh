#!/bin/bash
# 发布后更新 Homebrew tap 里的 cask（CI 用）：scripts/update-homebrew-tap.sh <版本> <zip 的 sha256>
# 需要环境变量 TAP_DEPLOY_KEY：tap 仓库的部署密钥（有写权限）。
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?版本}"
SHA256="${2:?sha256}"
REPO="${GITHUB_REPOSITORY:?}"
TAP_REPO="${TAP_REPO:-${GITHUB_REPOSITORY_OWNER}/homebrew-tap}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
install -m 600 /dev/null "$WORK/key"
printf '%s\n' "$TAP_DEPLOY_KEY" > "$WORK/key"
export GIT_SSH_COMMAND="ssh -i $WORK/key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

git clone --depth 1 "git@github.com:$TAP_REPO.git" "$WORK/tap"
mkdir -p "$WORK/tap/Casks"
sed -e "s|@VERSION@|$VERSION|g" -e "s|@SHA256@|$SHA256|g" -e "s|@REPO@|$REPO|g" \
    packaging/macslim.rb.template > "$WORK/tap/Casks/macslim.rb"
cd "$WORK/tap"
git add Casks/macslim.rb
if git diff --cached --quiet; then
    echo "cask 没有变化"
    exit 0
fi
git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -m "macslim $VERSION"
git push origin HEAD
echo "已更新 ${TAP_REPO}：macslim $VERSION"
