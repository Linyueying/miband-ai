#!/usr/bin/env bash
# 生成一套全新的两端同源签名证书：
#   - 手表端 RPK：watch/sign/{release,debug}/{certificate,private}.pem（以及 watch/sign/）
#   - 手机端 APK：<out-dir>/bandai.keystore + app/android/bandai-keystore.properties
#
# 用法：
#   bash tools/gen-signing-key.sh [--out-dir ~/bandai-signing] [--alias bandai] [--password <口令>] [--force]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${HOME}/.bandai-signing"
ALIAS="bandai"
PASS=""
SUBJECT="/CN=BandAI/O=Personal"
FORCE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --out-dir) OUT_DIR="$2"; shift 2 ;;
    --alias)   ALIAS="$2"; shift 2 ;;
    --password) PASS="$2"; shift 2 ;;
    --subject) SUBJECT="$2"; shift 2 ;;
    --force)   FORCE=1; shift ;;
    -h|--help)
      echo "用法：$0 [--out-dir DIR] [--alias NAME] [--password PASS] [--subject SUBJ] [--force]"
      exit 0
      ;;
    *)
      echo "未知参数：$1" >&2
      exit 1
      ;;
  esac
done

for cmd in openssl keytool; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "✗ 缺少命令：$cmd" >&2
    exit 1
  fi
done

if [ -z "$PASS" ]; then
  PASS="$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 20)"
  echo "→ 未指定密码，已自动生成随机 20 位口令"
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
KEYSTORE="$OUT_DIR/bandai.keystore"
CERT_PEM="$OUT_DIR/certificate.pem"
KEY_PEM="$OUT_DIR/private.pem"

if [ "$FORCE" -ne 1 ] && { [ -f "$KEYSTORE" ] || [ -f "$CERT_PEM" ] || [ -f "$KEY_PEM" ]; }; then
  echo "✗ $OUT_DIR 已存在签名文件；为防覆盖导致无法覆盖升级已安装应用，已中止。" >&2
  echo "  如确定要重新生成，请加 --force 或指定新的 --out-dir。" >&2
  exit 1
fi

echo "→ 生成 RSA 2048 密钥与自签名 X.509 证书（有效期 10 年）…"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -subj "$SUBJECT" \
  -keyout "$KEY_PEM" \
  -out "$CERT_PEM" 2>/dev/null
chmod 600 "$KEY_PEM"

echo "→ 使用同一对密钥打包 Android Keystore (PKCS12)…"
openssl pkcs12 -export \
  -in "$CERT_PEM" \
  -inkey "$KEY_PEM" \
  -name "$ALIAS" \
  -out "$KEYSTORE" \
  -passout "pass:$PASS"
chmod 600 "$KEYSTORE"

# 核对两端证书 SHA-256 指纹必须完全一致
PEM_FP="$(openssl x509 -in "$CERT_PEM" -noout -fingerprint -sha256 | sed 's/^.*=//')"
KS_FP="$(keytool -list -v -keystore "$KEYSTORE" -alias "$ALIAS" -storepass "$PASS" 2>/dev/null \
  | awk '/SHA256:/ {print $2; exit}')"

if [ -z "$PEM_FP" ] || [ "$PEM_FP" != "$KS_FP" ]; then
  echo "✗ 指纹比对失败！PEM=$PEM_FP KEYSTORE=$KS_FP" >&2
  exit 1
fi

# 同步到手表端（兼容 aiot-toolkit 读 sign/release/、sign/debug/ 或 sign/）
mkdir -p "$REPO_ROOT/watch/sign/release" "$REPO_ROOT/watch/sign/debug"
for dir in "$REPO_ROOT/watch/sign" "$REPO_ROOT/watch/sign/release" "$REPO_ROOT/watch/sign/debug"; do
  cp "$CERT_PEM" "$dir/certificate.pem"
  cp "$KEY_PEM"  "$dir/private.pem"
  chmod 600 "$dir/private.pem"
done

# 写入手机端签名配置文件（已在 .gitignore 忽略）
PROPS="$REPO_ROOT/app/android/bandai-keystore.properties"
cat > "$PROPS" <<EOF
storeFile=$KEYSTORE
password=$PASS
alias=$ALIAS
EOF
chmod 600 "$PROPS"

echo ""
echo "✓ 独立签名已就绪，两端证书指纹完全一致："
echo "  SHA-256: $PEM_FP"
echo ""
echo "已写入本地文件（均已被 .gitignore 忽略，绝不会提交到 Git）："
echo "  · Keystore: $KEYSTORE"
echo "  · PEM:      $CERT_PEM / $KEY_PEM"
echo "  · Watch:    watch/sign/{,release/,debug/}{certificate,private}.pem"
echo "  · Android:  app/android/bandai-keystore.properties"
echo ""
echo "如需配置 GitHub Actions 自动发布，请在仓库 Settings → Secrets → Actions 添加："
echo "  RPK_CERT_PEM          = $(basename "$CERT_PEM") 原文"
echo "  RPK_KEY_PEM           = $(basename "$KEY_PEM") 原文"
echo "  BANDAI_KEYSTORE_B64   = base64 -w 0 '$KEYSTORE'"
echo "  BANDAI_KEYSTORE_PASS  = $PASS"
echo "  BANDAI_KEYSTORE_ALIAS = $ALIAS"
echo ""
echo "⚠ 请务必离线备份 $OUT_DIR，以后升级同一应用必须复用这套证书。"
