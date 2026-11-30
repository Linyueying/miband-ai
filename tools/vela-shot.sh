#!/bin/bash
# 构建 rpk + 起 Vela 模拟器 + 截图（无 GUI 服务器）
# 用法: scripts/vela-shot.sh [帧数] [间隔秒]      环境变量 VVD / VELA_PROJECT
#
# 说明：`aiot start` 在装完包、拉起应用后常报 "Start <pkg> timeout" 并以
# ERR_UNHANDLED_REJECTION 退出——那是调试握手超时，应用本身已启动、模拟器进程也还在，
# 所以这里不看 aiot 的退出码，改用 adb 判断就绪并截图（adb emu screenrecord screenshot）。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJ=${VELA_PROJECT:-$ROOT/watch}
VVD=${VVD:-Vela_BandAI}
N=${1:-6}
GAP=${2:-2}
export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT:-$ROOT/.toolchain/android-sdk}
export PATH=$ANDROID_SDK_ROOT/platform-tools:$PATH
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-amd64}
PKG=$(python3 -c "import json;print(json.load(open('$PROJ/src/manifest.json'))['package'])")
SHOTS=${SHOTS:-/tmp/bandai-shots}

cd "$PROJ" || exit 1
# 模拟器重装要换 versionCode，否则装完跑的还是旧包（真机同理）
if [ "${NO_BUMP:-0}" != "1" ]; then
  python3 - "$PROJ/src/manifest.json" <<'PY2'
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding='utf-8'))
d['versionCode'] = int(d.get('versionCode', 1)) + 1
json.dump(d, open(p, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('versionCode ->', d['versionCode'])
PY2
fi

echo "[1/6] 构建"
./node_modules/.bin/aiot build --enable-jsc --complete-feature > /tmp/vela-build.log 2>&1 || { tail -5 /tmp/vela-build.log; exit 1; }
ls -l dist/*.rpk | tail -1

echo "[2/6] 重启模拟器栈"
for p in $(ps -eo pid,args | awk '$2=="node" && $3 ~ /aiot/ {print $1}'); do kill -9 "$p" 2>/dev/null; done
ps -eo pid,args | grep "[q]emu-system" | awk '{print $1}' | while read -r p; do kill -9 "$p" 2>/dev/null; done
pkill -x Xvfb 2>/dev/null
sleep 2
rm -f ${VELA_HOME:-$HOME/.vela}/vvd/${VVD}.vvd/*.lock 2>/dev/null
Xvfb :99 -screen 0 700x700x24 > /tmp/xvfb.log 2>&1 &
sleep 1
DISPLAY=:99 matchbox-window-manager -use_titlebar no > /tmp/wm.log 2>&1 &
sleep 1
( printf 'y\n' | DISPLAY=:99 "$PROJ/node_modules/.bin/aiot" start --disableNSH --complete-feature --enable-jsc > /tmp/vela-run.log 2>&1 ) &

echo "[3/6] 等设备 + 装包（最多 240s）"
adb start-server >/dev/null 2>&1
ok=0
for _ in $(seq 1 120); do
  if adb devices 2>/dev/null | grep -q "emulator-5554[[:space:]]*device"; then
    if adb -s emulator-5554 shell "pm list packages" 2>/dev/null | grep -q "$PKG"; then ok=1; break; fi
  fi
  sleep 2
done
[ "$ok" = 1 ] || { echo "❌ 模拟器/应用未就绪"; tail -8 /tmp/vela-run.log; exit 1; }

echo "[4/6] 等应用画出首帧（黑屏则继续等，最多 180s）"
rm -rf "$SHOTS"; mkdir -p "$SHOTS"
grab() {  # 取一帧到 $1
  adb -s emulator-5554 emu screenrecord screenshot "$SHOTS" >/dev/null 2>&1
  local f
  f=$(ls -t "$SHOTS"/Screenshot_*.png 2>/dev/null | head -1)
  [ -n "$f" ] && mv "$f" "$1"
}
warm=0
for _ in $(seq 1 60); do
  grab /tmp/_warm.png
  m=$(convert /tmp/_warm.png -format "%[fx:mean]" info: 2>/dev/null || echo 0)
  if python3 -c "import sys;sys.exit(0 if float('$m' or 0) > 0.01 else 1)" 2>/dev/null; then warm=1; break; fi
  sleep 3
done
[ "$warm" = 1 ] && echo "   首帧已渲染 (mean=$m)" || echo "   ⚠️ 180s 内仍全黑——按已知坑先怀疑容器/布局，别只怪环境"

echo "[5/6] 连拍 → $SHOTS"
i=0
while [ "$i" -lt "$N" ]; do
  adb -s emulator-5554 emu screenrecord screenshot "$SHOTS" >/dev/null 2>&1
  f=$(ls -t "$SHOTS"/Screenshot_*.png 2>/dev/null | head -1)
  [ -n "$f" ] && mv "$f" "$SHOTS/f$(printf %02d "$i").png"
  i=$((i + 1)); sleep "$GAP"
done
ls -l "$SHOTS"/*.png

echo "=== OCR ==="
for f in "$SHOTS"/f*.png; do
  echo "== $f ($(identify -format '%wx%h' "$f"))"
  convert "$f" -resize 300% /tmp/_ocr.png && tesseract /tmp/_ocr.png - -l chi_sim --psm 6 2>/dev/null | grep -v '^[[:space:]]*$' | head -8
done
