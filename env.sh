#!/usr/bin/env bash
# 统一环境变量。换机器时只要改 ANDROID_SDK_ROOT / JAVA_HOME 两处（或用同名环境变量覆盖）。
# 用法：source ./env.sh
export BANDAI_HOME="${BANDAI_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"

# Android 命令行 SDK（需含 platforms;android-33 与 build-tools;35.0.0）
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$BANDAI_HOME/.toolchain/android-sdk}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-amd64}"

export PATH="$JAVA_HOME/bin:$ANDROID_SDK_ROOT/platform-tools:$ANDROID_SDK_ROOT/build-tools/35.0.0:$PATH"
