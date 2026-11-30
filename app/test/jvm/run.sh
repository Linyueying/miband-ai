#!/usr/bin/env bash
# 手机端链路稳定性实测（JVM 直跑，不需要模拟器/真机）。
#
# 起一个本地假供应商，把 ChatProxy + Jobs + Outbox 跑一遍：
#   同 rid 重发只请求一次 / 请求中重发只补 ack / 上下文按会话带全 / 503 自动重试 / 答案进发件箱
#
# 用法：bash test/jvm/run.sh
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
AJ=${ANDROID_JAR:-/opt/bandai-dev/toolchain/android-sdk/platforms/android-33/android.jar}
SDK=$ROOT/android/app/libs/bandai-sdk.jar
JAR=$ROOT/test/jvm/lib/json.jar
OUT=$ROOT/build/jvmtest

[ -f "$AJ" ] || { echo "缺 android.jar：$AJ（source /opt/bandai-dev/env.sh 后重试）"; exit 1; }
[ -f "$SDK" ] || { echo "缺 bandai-sdk.jar：$SDK"; exit 1; }
if [ ! -f "$JAR" ]; then
  echo "下载 org.json（仅测试用）…"
  curl -sSL -o "$JAR" https://repo1.maven.org/maven2/org/json/json/20240303/json-20240303.jar
fi

JAVAC=${JAVA_HOME:+$JAVA_HOME/bin/}javac
JAVA=${JAVA_HOME:+$JAVA_HOME/bin/}java
# org.json 走真实现（android.jar 里的是抛 Stub! 的空壳），所以 json.jar 要排在 android.jar 前面
CP_APP="$OUT/stub:$OUT/app:$JAR:$SDK:$AJ"

rm -rf "$OUT"
mkdir -p "$OUT/app" "$OUT/stub" "$OUT/test"

# 只编链路相关类：MainActivity/LinkService 依赖 Flutter 与 FlutterActivity，这里用不上
"$JAVAC" -nowarn -encoding UTF-8 -cp "$AJ:$SDK" -d "$OUT/app" \
  $(find "$ROOT/android/app/src/main/java/com/yueying/bandai_clean" -name '*.java' \
      ! -name MainActivity.java ! -name LinkService.java ! -name BootReceiver.java)

# 编译期用的是 android.jar，运行期用同名的最小桩（Context / SharedPreferences）
"$JAVAC" -nowarn -encoding UTF-8 -d "$OUT/stub" "$ROOT"/test/jvm/stub/android/content/*.java
"$JAVAC" -nowarn -encoding UTF-8 -cp "$CP_APP" -d "$OUT/test" "$ROOT/test/jvm/ReliabilityTest.java"

"$JAVA" -cp "$CP_APP:$OUT/test" ReliabilityTest
