#!/usr/bin/env bash
set -euo pipefail

# ScreenPen を署名する自己署名証明書を作り、ログインキーチェーンに入れる (一度だけ実行する)。
# 同じ証明書で署名し続けると、ビルドし直しても「画面収録」の許可が外れない。

NAME="ScreenPen Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
  echo "  already exists: $NAME"
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
CFG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -days 3650 -config "$tmp/cfg" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" -passout pass:screenpen
security import "$tmp/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P screenpen -T /usr/bin/codesign
echo "  created: $NAME"
