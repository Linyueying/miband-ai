#!/bin/bash
# 往"已经在跑"的模拟器里装一个 rpk 并截图 OCR（迭代用，不重启栈）
# 用法: scripts/emu-shot.sh [rpk路径] [输出目录]
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ANDROID_SDK_ROOT=${ANDROID_SDK_ROOT:-$ROOT/.toolchain/android-sdk}
export PATH=$ANDROID_SDK_ROOT/platform-tools:$PATH
RPK=${1:-$(ls -t "$ROOT"/watch/dist/*.rpk | head -1)}
OUT=${2:-/tmp/shot}
PKG=$(python3 -c "import zipfile,json,sys;print(json.loads(zipfile.ZipFile(sys.argv[1]).read('manifest.json'))['package'])" "$RPK")

adb start-server >/dev/null 2>&1
if ! adb devices | grep -q "emulator-5554[[:space:]]*device"; then echo "❌ 模拟器没在跑"; exit 1; fi
echo "install: $(adb -s emulator-5554 push "$RPK" /data/local/tmp/x.rpk >/dev/null 2>&1; adb -s emulator-5554 shell "pm install /data/local/tmp/x.rpk" 2>&1 | tail -1)"
adb -s emulator-5554 shell "am start $PKG" >/dev/null 2>&1
sleep "${WAIT:-10}"
rm -rf "$OUT"; mkdir -p "$OUT"
adb -s emulator-5554 emu screenrecord screenshot "$OUT" >/dev/null 2>&1
f=$(ls -t "$OUT"/*.png 2>/dev/null | head -1)
[ -z "$f" ] && { echo "❌ 截图失败"; exit 1; }
echo "shot: $f ($(identify -format '%wx%h %b' "$f"))"
convert "$f" -resize 300% /tmp/_shot_ocr.png && tesseract /tmp/_shot_ocr.png - -l chi_sim --psm 6 2>/dev/null | grep -v '^[[:space:]]*$'
