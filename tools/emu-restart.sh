#!/bin/bash
# 重启模拟器栈 → 装指定 rpk → 启动 → 截图 OCR（迭代用；不重绘时必须走这条）
# 用法: scripts/emu-restart.sh [rpk路径] [输出目录]
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT:-$ROOT/.toolchain/android-sdk}
export PATH=$ANDROID_SDK_ROOT/platform-tools:$PATH
# 同版本号装不上（模拟器会跳过），迭代前先提版
if [ "${NO_BUMP:-0}" != "1" ]; then
  python3 - $ROOT/watch/src/manifest.json <<'PY2'
import json,sys
p=sys.argv[1]; d=json.load(open(p,encoding='utf-8'))
d['versionCode']=int(d.get('versionCode',1))+1
json.dump(d,open(p,'w',encoding='utf-8'),ensure_ascii=False,indent=2)
print('versionCode ->',d['versionCode'])
PY2
  ( cd "$ROOT/watch" && node_modules/.bin/aiot build --complete-feature --enable-jsc >/tmp/vela-build.log 2>&1 ) || { tail -5 /tmp/vela-build.log; exit 1; }
fi
RPK=${1:-$(ls -t "$ROOT"/watch/dist/*.rpk | head -1)}
OUT=${2:-/tmp/shot}
PKG=$(python3 -c "import zipfile,json,sys;print(json.loads(zipfile.ZipFile(sys.argv[1]).read('manifest.json'))['package'])" "$RPK")
EMU=${VELA_HOME:-$HOME/.vela}/sdk/emulator/linux-x86_64/emulator

ps -eo pid,args | grep "[q]emu-system" | awk '{print $1}' | while read -r p; do kill -9 "$p" 2>/dev/null; done
pkill -x Xvfb 2>/dev/null
sleep 2
rm -f ${VELA_HOME:-$HOME/.vela}/vvd/Vela_BandAI.vvd/*.lock 2>/dev/null
Xvfb :99 -screen 0 700x700x24 >/tmp/xvfb.log 2>&1 & sleep 1
DISPLAY=:99 matchbox-window-manager -use_titlebar no >/tmp/wm.log 2>&1 & sleep 1
( DISPLAY=:99 ANDROID_SDK_ROOT=$ANDROID_SDK_ROOT "$EMU" -vela -avd Vela_BandAI -no-snapshot -show-kernel \
  -network-user-mode-options hostfwd=tcp:127.0.0.1:10055-10.0.2.15:101 \
  -qemu -device virtio-snd,bus=virtio-mmio-bus.2 -allow-host-audio -semihosting > /tmp/emu-direct.log 2>&1 ) &

adb start-server >/dev/null 2>&1
ok=0
for _ in $(seq 1 90); do
  adb devices 2>/dev/null | grep -q "emulator-5554[[:space:]]*device" && { ok=1; break; }
  sleep 2
done
[ "$ok" = 1 ] || { echo "❌ 模拟器没起来"; tail -8 /tmp/emu-direct.log; exit 1; }

adb -s emulator-5554 push "$RPK" /data/local/tmp/x.rpk >/dev/null 2>&1
echo "install: $(adb -s emulator-5554 shell "pm install /data/local/tmp/x.rpk" 2>&1 | tail -1)"
adb -s emulator-5554 shell "am start $PKG" >/dev/null 2>&1

# 等首帧有内容（不是全黑）
rm -rf "$OUT"; mkdir -p "$OUT"
for _ in $(seq 1 40); do
  adb -s emulator-5554 emu screenrecord screenshot "$OUT" >/dev/null 2>&1
  f=$(ls -t "$OUT"/Screenshot_*.png 2>/dev/null | head -1)
  if [ -n "$f" ]; then
    m=$(convert "$f" -format "%[fx:mean]" info: 2>/dev/null || echo 0)
    if python3 -c "import sys;sys.exit(0 if float('$m' or 0) > 0.01 else 1)" 2>/dev/null; then break; fi
  fi
  sleep 3
done
f=$(ls -t "$OUT"/Screenshot_*.png 2>/dev/null | head -1)
[ -z "$f" ] && { echo "❌ 截图失败"; exit 1; }
cp -f "$f" "$OUT/cur.png"
echo "shot: $OUT/cur.png ($(identify -format '%wx%h %b' "$f"))"
convert "$f" -resize 300% /tmp/_shot_ocr.png && tesseract /tmp/_shot_ocr.png - -l chi_sim --psm 6 2>/dev/null | grep -v '^[[:space:]]*$'
