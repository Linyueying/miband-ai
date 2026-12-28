#!/usr/bin/env bash
# Create a personal signing identity locally and optionally set repository secrets.
# Never run with bash -x. No private values are printed.
set +x
set -euo pipefail
umask 077

REPO='Linyueying/miband-ai'
KEY_DIR="$HOME/.miband-ai-signing"
DOWNLOADS="$HOME/storage/downloads"
MODE="${1:-}"
case "$MODE" in ''|--prepare-only) ;; *) echo 'Usage: bash mobile-signing-setup.sh [--prepare-only]' >&2; exit 2;; esac
fail() { printf '错误：%s\n' "$*" >&2; exit 1; }
for cmd in openssl keytool base64 mktemp; do
  command -v "$cmd" >/dev/null || fail "缺少 $cmd；请先在 Termux 安装依赖。"
done
if [[ "$MODE" != --prepare-only ]]; then
  command -v gh >/dev/null || fail '缺少 GitHub CLI（pkg install gh）。'
fi
[[ -d "$DOWNLOADS" && -w "$DOWNLOADS" ]] || fail '请先执行 termux-setup-storage 并授予存储访问权限，再运行本脚本。'
[[ -t 0 ]] || fail '请直接在 Termux 中运行，不要将脚本管道输入 bash。'

work=$(mktemp -d "$HOME/.miband-signing-work.XXXXXXXX")
trap 'rm -rf -- "$work"; unset MIBAND_KEYSTORE_PASSWORD backup_pass backup_again' EXIT

# Never replace an existing local identity.
if [[ ! -e "$KEY_DIR" && ! -L "$KEY_DIR" ]]; then
  mkdir "$work/identity"
  printf '%s' "$(openssl rand -hex 24)" > "$work/identity/keystore-pass.txt"
  printf '%s' bandai > "$work/identity/keystore-alias.txt"
  openssl genrsa -traditional -out "$work/identity/private.pem" 2048 2>/dev/null
  openssl req -new -x509 -sha256 -days 9125 \
    -key "$work/identity/private.pem" -subj '/O=Yueying/CN=miband-ai' \
    -out "$work/identity/certificate.pem"
  MIBAND_KEYSTORE_PASSWORD=$(cat "$work/identity/keystore-pass.txt")
  export MIBAND_KEYSTORE_PASSWORD
  openssl pkcs12 -export -name bandai -in "$work/identity/certificate.pem" \
    -inkey "$work/identity/private.pem" -out "$work/identity/bandai.keystore" \
    -passout env:MIBAND_KEYSTORE_PASSWORD
  mv -T -n "$work/identity" "$KEY_DIR"
  [[ ! -d "$work/identity" ]] || fail '本地证书目录已存在，未覆盖。请重新运行。'
  echo '已生成新的个人签名身份。'
else
  [[ -d "$KEY_DIR" && ! -L "$KEY_DIR" ]] || fail '证书路径异常，未覆盖。'
  echo '检测到已有本地签名身份：将继续使用，不重新生成。'
fi
for file in certificate.pem private.pem bandai.keystore keystore-pass.txt keystore-alias.txt; do
  [[ -s "$KEY_DIR/$file" && ! -L "$KEY_DIR/$file" ]] || fail "本地身份不完整：$file。请先恢复备份，不要生成新证书。"
done
chmod 700 "$KEY_DIR"
chmod 600 "$KEY_DIR"/{private.pem,bandai.keystore,keystore-pass.txt,keystore-alias.txt}
MIBAND_KEYSTORE_PASSWORD=$(cat "$KEY_DIR/keystore-pass.txt")
export MIBAND_KEYSTORE_PASSWORD
alias=$(cat "$KEY_DIR/keystore-alias.txt")
cert_fp=$(openssl x509 -in "$KEY_DIR/certificate.pem" -outform DER | openssl dgst -sha256 | awk '{print $NF}')
ks_fp=$(keytool -exportcert -storetype PKCS12 -keystore "$KEY_DIR/bandai.keystore" \
  -alias "$alias" -storepass:env MIBAND_KEYSTORE_PASSWORD | openssl dgst -sha256 | awk '{print $NF}')
key_fp=$(openssl pkey -in "$KEY_DIR/private.pem" -pubout -outform DER | openssl dgst -sha256 | awk '{print $NF}')
pub_fp=$(openssl x509 -in "$KEY_DIR/certificate.pem" -pubkey -noout | openssl pkey -pubin -outform DER | openssl dgst -sha256 | awk '{print $NF}')
[[ "$cert_fp" == "$ks_fp" && "$key_fp" == "$pub_fp" ]] || fail '手机和手环证书不匹配，未上传。'
printf '%s\n' "$cert_fp" > "$KEY_DIR/fingerprint.txt"
printf '双端证书一致，公开 SHA-256 指纹：%s\n' "$cert_fp"
unset MIBAND_KEYSTORE_PASSWORD

# Encrypt and verify a portable backup before sending any secrets to GitHub.
# The backup passphrase is chosen on the phone and never transmitted.
while :; do
  read -r -s -p '请设置备份加密密码（至少 12 个字符）：' backup_pass; printf '\n'
  read -r -s -p '再次输入备份密码：' backup_again; printf '\n'
  if [[ ${#backup_pass} -ge 12 && "$backup_pass" == "$backup_again" ]]; then break; fi
  echo '密码太短或两次输入不一致，请重试。'
done
# A password-protected PKCS#12 holds the same key and certificate; it is
# recoverable with OpenSSL/keytool even if the phone and local keystore are lost.
backup="$work/signing-backup.p12"
openssl pkcs12 -export -name "$alias" -in "$KEY_DIR/certificate.pem" \
  -inkey "$KEY_DIR/private.pem" -out "$backup" -passout fd:3 3<<<"$backup_pass"
backup_key_fp=$(openssl pkcs12 -in "$backup" -nocerts -nodes -passin fd:3 3<<<"$backup_pass" \
  | openssl pkey -pubout -outform DER | openssl dgst -sha256 | awk '{print $NF}')
backup_cert_fp=$(openssl pkcs12 -in "$backup" -clcerts -nokeys -passin fd:3 3<<<"$backup_pass" \
  | openssl x509 -outform DER | openssl dgst -sha256 | awk '{print $NF}')
[[ "$backup_key_fp" == "$key_fp" && "$backup_cert_fp" == "$cert_fp" ]] || fail '加密备份内的证书或密钥校验失败。'
unset backup_pass backup_again
# Random suffix prevents replacing older encrypted backups.
backup_name="miband-ai-signing-${cert_fp:0:12}-$(date +%Y%m%d-%H%M%S)-$(openssl rand -hex 3).p12"
cp -- "$backup" "$DOWNLOADS/$backup_name"
cmp -s "$backup" "$DOWNLOADS/$backup_name" || fail '备份复制校验失败。'
printf '已完成加密备份：Downloads/%s\n' "$backup_name"
echo '请将此加密文件复制到另一处可靠存储，并单独保存备份密码。'
[[ "$MODE" != --prepare-only ]] || exit 0

if ! gh auth status --hostname github.com >/dev/null 2>&1; then
  echo '请在浏览器中完成 GitHub 官方登录授权。'
  gh auth login --hostname github.com --web --git-protocol https
fi
account=$(gh api --hostname github.com user --jq .login)
[[ "${account,,}" == 'linyueying' ]] || fail "当前 GitHub 登录账号为 $account，不是仓库所有者 Linyueying；未上传。"
secrets=(RPK_CERT_PEM RPK_KEY_PEM BANDAI_KEYSTORE_B64 BANDAI_KEYSTORE_PASS BANDAI_KEYSTORE_ALIAS)
existing=$(gh secret list --repo "$REPO" --json name --jq '.[].name')
for name in "${secrets[@]}"; do
  if grep -Fxq "$name" <<<"$existing"; then
    fail "仓库已存在 $name。为避免覆盖正式签名，未提交任何新 Secrets。请先确认旧证书归属。"
  fi
done
printf '即将把同一套签名证书配置到 %s（仅 GitHub Actions Secrets，不会提交到代码）。\n' "$REPO"
read -r -p '是否确认配置全部五项？输入 YES 继续：' confirm
[[ "$confirm" == YES ]] || { echo '已保留本地证书和加密备份，未上传。'; exit 0; }
# Recheck immediately before modifying remote state.
existing=$(gh secret list --repo "$REPO" --json name --jq '.[].name')
for name in "${secrets[@]}"; do
  if grep -Fxq "$name" <<<"$existing"; then fail "仓库已存在 $name，未上传。"; fi
done
# These are five independent writes, not atomic; stop on any error.
# Never echo values or place them in command-line arguments.
trap 'echo "配置过程中断。已生成的本地证书及加密备份仍在；部分 Secrets 可能已写入，请勿自行删除或重建证书。" >&2' ERR
gh secret set RPK_CERT_PEM --repo "$REPO" < "$KEY_DIR/certificate.pem"
gh secret set RPK_KEY_PEM --repo "$REPO" < "$KEY_DIR/private.pem"
base64 -w0 "$KEY_DIR/bandai.keystore" | gh secret set BANDAI_KEYSTORE_B64 --repo "$REPO"
gh secret set BANDAI_KEYSTORE_PASS --repo "$REPO" < "$KEY_DIR/keystore-pass.txt"
gh secret set BANDAI_KEYSTORE_ALIAS --repo "$REPO" < "$KEY_DIR/keystore-alias.txt"
existing=$(gh secret list --repo "$REPO" --json name --jq '.[].name')
for name in "${secrets[@]}"; do
  grep -Fxq "$name" <<<"$existing" || fail "未找到 $name，请勿重新生成证书。"
done
trap - ERR
echo '完成：五项 Secrets 均已存在。请保留同一套证书用于以后更新。'
echo '注意：是否能构建及在手环上通信，仍要用已推送的新构建流程和真机验证。'
