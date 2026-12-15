#!/bin/bash
# 在登录钥匙串里创建一个自签名的代码签名证书 "Deep Clean Local Signing"，只给这台 Mac 自己用。
# 有了它，每次重新编译后签名身份不变，"完全磁盘访问权限"和"App 管理"不用重新授权。
# 证书已经存在时什么都不做。
set -euo pipefail

NAME="Deep Clean Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
OUT_DIR="$HOME/Library/Application Support/Deep Clean"
# 明确用系统自带的 LibreSSL：Homebrew 的 OpenSSL 3 导出的 p12 用的算法，security import 读不了。
OPENSSL=/usr/bin/openssl

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "证书 \"$NAME\" 已经存在，什么都不做。"
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no

[dn]
CN = $NAME

[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null

# p12 只是导入时的中转文件，密码随机生成，用完和文件一起删掉。
PASS="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -passout "pass:$PASS" -out "$TMP/identity.p12"

security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign

mkdir -p "$OUT_DIR"
cp "$TMP/cert.pem" "$OUT_DIR/signing-cert.pem"

echo "已在登录钥匙串里创建 \"$NAME\"。证书副本：$OUT_DIR/signing-cert.pem"
echo "下一步：scripts/build-app.sh"
