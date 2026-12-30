#!/usr/bin/env bash
# 手机端链路稳定性实测（JVM 直跑，不需要模拟器/真机）。
#
# 起一个本地假供应商，把 ChatProxy + Jobs + Outbox + RequestLog + ChatLog 全跑一遍：
#   同 rid 重发只请求一次 / 请求中重发只补 ack / 上下文按会话带全 / 503 自动重试 / 答案进发件箱
#
# 用法：bash app/test/jvm/run.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REPO_ROOT="$(cd "$ROOT/.." && pwd)"
OUT="$ROOT/build/jvmtest"

find_android_jar() {
  if [ -n "${ANDROID_JAR:-}" ] && [ -f "$ANDROID_JAR" ]; then
    echo "$ANDROID_JAR"
    return 0
  fi
  local roots=()
  [ -n "${ANDROID_SDK_ROOT:-}" ] && roots+=("$ANDROID_SDK_ROOT")
  [ -n "${ANDROID_HOME:-}" ] && roots+=("$ANDROID_HOME")
  roots+=("$REPO_ROOT/.toolchain/android-sdk" "/opt/android-sdk" "$HOME/Android/Sdk")
  for r in "${roots[@]}"; do
    [ -d "$r/platforms" ] || continue
    local found
    found="$(ls -1 "$r"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -n 1 || true)"
    if [ -n "$found" ] && [ -f "$found" ]; then
      echo "$found"
      return 0
    fi
  done
  return 1
}

AJ="$(find_android_jar || true)"
if [ -z "$AJ" ]; then
  echo "✗ 找不到 android.jar：请设置 ANDROID_SDK_ROOT 或 ANDROID_JAR（例如 platforms/android-34/android.jar）" >&2
  exit 1
fi

AAR="$ROOT/android/app/libs/xms-wearable-lib_1.4_release.aar"
if [ ! -f "$AAR" ]; then
  echo "→ 未找到小米官方 SDK AAR，自动执行 tools/fetch-xms-sdk.sh…"
  bash "$REPO_ROOT/tools/fetch-xms-sdk.sh"
fi

rm -rf "$OUT"
mkdir -p "$OUT/app" "$OUT/stub" "$OUT/test" "$OUT/json"

SDK_JAR="$OUT/xms-classes.jar"
unzip -p "$AAR" classes.jar > "$SDK_JAR"

# org.json：优先使用 JSON_JAR，其次尝试 Maven，若被限流则回退到 GitHub stleary/JSON-java 源码编译
JAR="${JSON_JAR:-$ROOT/test/jvm/lib/json.jar}"
mkdir -p "$(dirname "$JAR")"
JSON_CP=""
if [ -f "$JAR" ] && jar tf "$JAR" >/dev/null 2>&1; then
  JSON_CP="$JAR"
else
  rm -f "$JAR"
  echo "→ 获取 org.json（仅测试用）…"
  if curl -fsSL -o "$JAR" https://repo1.maven.org/maven2/org/json/json/20240303/json-20240303.jar \
     && jar tf "$JAR" >/dev/null 2>&1; then
    JSON_CP="$JAR"
  else
    rm -f "$JAR"
    echo "… Maven 下载不可用，改从 GitHub 拉取 stleary/JSON-java 源码编译…"
    git clone --depth 1 https://github.com/stleary/JSON-java.git "$OUT/json-src" >/dev/null 2>&1
    "${JAVA_HOME:+$JAVA_HOME/bin/}javac" -nowarn -encoding UTF-8 -d "$OUT/json" \
      "$OUT"/json-src/src/main/java/org/json/*.java
    JSON_CP="$OUT/json"
  fi
fi

JAVAC="${JAVA_HOME:+$JAVA_HOME/bin/}javac"
JAVA="${JAVA_HOME:+$JAVA_HOME/bin/}java"
# org.json 走真实现（android.jar 里的是抛 Stub! 的空壳），所以必须排在 android.jar 前面
CP_APP="$OUT/stub:$OUT/app:$JSON_CP:$SDK_JAR:$AJ"

# 只编链路相关类：MainActivity/LinkService 依赖 Flutter 与 FlutterActivity，这里用不上
"$JAVAC" -nowarn -encoding UTF-8 -cp "$AJ:$SDK_JAR" -d "$OUT/app" \
  $(find "$ROOT/android/app/src/main/java/com/yueying/bandai_clean" -name '*.java' \
      ! -name MainActivity.java ! -name LinkService.java ! -name BootReceiver.java)

# 编译期用的是 android.jar，运行期用同名的最小桩（Context / SharedPreferences）
"$JAVAC" -nowarn -encoding UTF-8 -d "$OUT/stub" "$ROOT"/test/jvm/stub/android/content/*.java
"$JAVAC" -nowarn -encoding UTF-8 -cp "$CP_APP" -d "$OUT/test" "$ROOT"/test/jvm/*Test.java

"$JAVA" -cp "$CP_APP:$OUT/test" com.yueying.bandai_clean.core.ReplyDeadlineTest
"$JAVA" -cp "$CP_APP:$OUT/test" com.yueying.bandai_clean.core.OutboxTest
"$JAVA" -cp "$CP_APP:$OUT/test" com.yueying.bandai_clean.XmsLinkTest
"$JAVA" -cp "$CP_APP:$OUT/test" com.yueying.bandai_clean.core.DeliveryTest "$REPO_ROOT/watch/test/delivery-peer.mjs"
"$JAVA" -cp "$CP_APP:$OUT/test" ReliabilityTest
