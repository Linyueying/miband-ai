#!/usr/bin/env bash
# 从小米 Vela 官方公开文档 CDN 拉取原版穿戴通信 SDK（xms-wearable-lib_1.4_release.aar）
# 官方文档页：https://iot.mi.com/vela/quickapp/zh/features/network/interconnect.html
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIBS_DIR="$REPO_ROOT/app/android/app/libs"
TARGET="$LIBS_DIR/xms-wearable-lib_1.4_release.aar"

DEMO_URL="${XMS_SDK_DEMO_URL:-https://cdn.cnbj3-fusion.fds.api.mi-img.com/quickapp-vela/interconnect_dev_test_demo.zip}"
AAR_ENTRY="interconnect_dev_test_demo/libs/xms-wearable-lib_1.4_release.aar"
EXPECTED_SHA256="9c40fd1c5409bb948523d503af71e2978ae522c35636afe7d64f474c0f6bc195"

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

mkdir -p "$LIBS_DIR"

if [ -f "$TARGET" ]; then
  GOT="$(sha256_of "$TARGET")"
  if [ "$GOT" = "$EXPECTED_SHA256" ]; then
    echo "✓ 已存在且校验通过：$TARGET"
    exit 0
  fi
  echo "… 本地 AAR 校验值不匹配（$GOT），重新下载"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "→ 下载小米官方 interconnect demo 包…"
curl -fL --retry 3 --retry-delay 2 -o "$TMP_DIR/demo.zip" "$DEMO_URL"

echo "→ 解压 $AAR_ENTRY…"
unzip -p "$TMP_DIR/demo.zip" "$AAR_ENTRY" > "$TMP_DIR/xms.aar"

GOT="$(sha256_of "$TMP_DIR/xms.aar")"
if [ "$GOT" != "$EXPECTED_SHA256" ]; then
  echo "✗ SHA-256 校验失败！" >&2
  echo "  期望：$EXPECTED_SHA256" >&2
  echo "  实际：$GOT" >&2
  exit 1
fi

mv "$TMP_DIR/xms.aar" "$TARGET"
echo "✓ 小米官方 SDK 已就绪：$TARGET (SHA-256: $GOT)"
