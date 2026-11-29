#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${CERT_NAME:-AgentScreen Local Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${CERT_NAME}\""; then
    echo "已存在有效的本地代码签名证书: ${CERT_NAME}"
    exit 0
fi

if ! command -v openssl >/dev/null 2>&1; then
    echo "错误: 未找到 openssl，请先安装（例如 brew install openssl）。" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d -t agentscreen-cert)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cfg" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = v3_code
prompt             = no

[ req_dn ]
CN = ${CERT_NAME}

[ v3_code ]
basicConstraints = critical, CA:false
keyUsage         = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

echo "==> [1/3] 生成 10 年有效期自签名代码签名证书 (${CERT_NAME})..."
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -days 3650 \
    -config "$TMP_DIR/cert.cfg" >/dev/null 2>&1

P12_PASS="$(openssl rand -hex 16)"
if ! openssl pkcs12 -export -legacy \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -out "$TMP_DIR/cert.p12" \
    -passout "pass:${P12_PASS}" >/dev/null 2>&1; then
    openssl pkcs12 -export \
        -inkey "$TMP_DIR/key.pem" \
        -in "$TMP_DIR/cert.pem" \
        -out "$TMP_DIR/cert.p12" \
        -passout "pass:${P12_PASS}" >/dev/null 2>&1
fi

echo "==> [2/3] 导入证书到登录钥匙串 (${KEYCHAIN})..."
security import "$TMP_DIR/cert.p12" \
    -k "$KEYCHAIN" \
    -P "$P12_PASS" \
    -T /usr/bin/codesign >/dev/null

echo "==> [3/3] 信任证书用于代码签名（系统将弹出一次密码或触控 ID 确认）..."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP_DIR/cert.pem"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"${CERT_NAME}\""; then
    # 清理此前 ad-hoc 签名遗留的旧 CDHash TCC 记录，避免系统设置开关与新证书签名不匹配
    tccutil reset Accessibility local.antigravity.AgentScreen >/dev/null 2>&1 || true
    tccutil reset ScreenCapture local.antigravity.AgentScreen >/dev/null 2>&1 || true

    echo ""
    echo "配置完成！后续运行 ./scripts/install_app.sh 或 ./scripts/build_app.sh 将自动使用「${CERT_NAME}」签名，"
    echo "已清理旧版 ad-hoc 签名的残留权限记录；重新安装并授权一次后，后续重编译将持久保留权限。"
else
    echo "警告: 证书已导入但尚未被识别为有效代码签名身份，请在「钥匙串访问」中检查「${CERT_NAME}」的信任设置。" >&2
    exit 1
fi
