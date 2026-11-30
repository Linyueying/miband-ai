#!/usr/bin/env bash
# 安装 Android 命令行 SDK 组件（platform-tools / platforms;android-33 / build-tools;35.0.0）
set -e
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK=${ANDROID_SDK_ROOT:-$ROOT/.toolchain/android-sdk}
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-amd64}
export PATH=$JAVA_HOME/bin:$PATH
SDKM=$SDK/cmdline-tools/latest/bin/sdkmanager

yes | "$SDKM" --sdk_root="$SDK" --licenses >/dev/null || true
"$SDKM" --sdk_root="$SDK" --install "platform-tools" "platforms;android-33" "build-tools;35.0.0"
"$SDKM" --sdk_root="$SDK" --list_installed
echo "✅ 组件就绪"; ls "$SDK"
