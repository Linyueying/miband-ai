#!/usr/bin/env python3
"""版本号一致性校验：发版前和 CI 里跑，防止五处版本号手动同步时漏改。

校验项：
  · app/pubspec.yaml 的 version 与 build.gradle.kts 的 versionName/versionCode 一致
  · build.gradle.kts 的 applicationId 与 watch/src/manifest.json 的 package 一致
  · BuildInfo.TAG 与 app/test/fixes_test.dart 里的 build 标记一致
  · README 顶部下载链接的手机/手环版本号与 pubspec / watch manifest 一致
  · --tag vX.Y.Z 时，tag 必须等于 v + 手环 versionName（canonical tag 口径）

README 只读不改：解析不到对应行就报错，说明 README 格式变了，需要同步更新本脚本的解析。
用法：python3 tools/check-versions.py [--tag v2.3.0]
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

errors = []


def fail(msg):
    errors.append(msg)


def read(rel):
    path = ROOT / rel
    if not path.exists():
        fail(f"{rel} 不存在")
        return ""
    return path.read_text(encoding="utf-8")


def search(pattern, text, what, rel):
    m = re.search(pattern, text, re.MULTILINE)
    if not m:
        fail(f"{rel} 里解析不到{what}（格式变了？请同步更新 tools/check-versions.py 的解析）")
        return None
    return m


def main():
    ap = argparse.ArgumentParser(description="校验双端版本号一致性")
    ap.add_argument("--tag", help="发布 tag，如 v2.3.0；必须等于 v + 手环 versionName")
    args = ap.parse_args()

    pubspec = read("app/pubspec.yaml")
    gradle = read("app/android/app/build.gradle.kts")
    build_info = read("app/android/app/src/main/java/com/yueying/bandai_clean/core/BuildInfo.java")
    readme = read("README.md")
    fixes_test = read("app/test/fixes_test.dart")

    try:
        manifest = json.loads(read("watch/src/manifest.json") or "{}")
    except json.JSONDecodeError as e:
        fail(f"watch/src/manifest.json 不是合法 JSON：{e}")
        manifest = {}

    # 手机端：pubspec vs gradle
    m = search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", pubspec, "version", "app/pubspec.yaml")
    pub_name, pub_code = (m.group(1), m.group(2)) if m else (None, None)
    m = search(r'versionName\s*=\s*"([^"]+)"', gradle, "versionName", "app/android/app/build.gradle.kts")
    gradle_name = m.group(1) if m else None
    m = search(r"versionCode\s*=\s*(\d+)", gradle, "versionCode", "app/android/app/build.gradle.kts")
    gradle_code = m.group(1) if m else None
    if pub_name and gradle_name and pub_name != gradle_name:
        fail(f"手机 versionName 不一致：pubspec {pub_name} vs build.gradle.kts {gradle_name}")
    if pub_code and gradle_code and pub_code != gradle_code:
        fail(f"手机 versionCode 不一致：pubspec +{pub_code} vs build.gradle.kts {gradle_code}")

    # 包名：applicationId vs watch manifest package
    m = search(r'applicationId\s*=\s*"([^"]+)"', gradle, "applicationId", "app/android/app/build.gradle.kts")
    app_id = m.group(1) if m else None
    watch_pkg = manifest.get("package")
    if not watch_pkg:
        fail("watch/src/manifest.json 里没有 package")
    if app_id and watch_pkg and app_id != watch_pkg:
        fail(f"包名不一致：applicationId {app_id} vs watch manifest package {watch_pkg}（interconnect 通道会匹配不上）")

    # 手环版本
    watch_name = manifest.get("versionName")
    watch_code = manifest.get("versionCode")
    if not watch_name:
        fail("watch/src/manifest.json 里没有 versionName")
    if watch_code is None:
        fail("watch/src/manifest.json 里没有 versionCode")

    # BuildInfo.TAG vs Dart 回归测试里的 build 标记
    m = search(r'TAG\s*=\s*"([^"]+)"', build_info, "TAG", "BuildInfo.java")
    tag_marker = m.group(1) if m else None
    m = search(r'"build":\s*"([^"]+)"', fixes_test, "build 标记", "app/test/fixes_test.dart")
    if m and tag_marker and m.group(1) != tag_marker:
        fail(f"构建标记不一致：BuildInfo.TAG {tag_marker} vs fixes_test.dart {m.group(1)}")

    # README 顶部下载链接版本号 vs 源码版本
    m = search(r"下载手机端 v(\d+\.\d+\.\d+)", readme, "手机端下载链接版本号", "README.md")
    if m and pub_name and m.group(1) != pub_name:
        fail(f"README 手机版本 {m.group(1)} 与 pubspec {pub_name} 不一致（发版后要更新 README 顶部下载链接）")
    m = search(r"下载手环端 v(\d+\.\d+\.\d+)", readme, "手环端下载链接版本号", "README.md")
    if m and watch_name and m.group(1) != watch_name:
        fail(f"README 手环版本 {m.group(1)} 与 manifest {watch_name} 不一致（发版后要更新 README 顶部下载链接）")

    # canonical tag：v<手环 versionName>
    if args.tag:
        if not re.fullmatch(r"v\d+\.\d+\.\d+", args.tag):
            fail(f"tag 格式不对：{args.tag}（canonical tag 是 v<手环 versionName>，如 v2.3.0）")
        elif watch_name and args.tag != f"v{watch_name}":
            fail(f"tag 与手环 versionName 不一致：tag {args.tag}，应为 v{watch_name}")

    if errors:
        print("✗ 版本号校验失败：")
        for e in errors:
            print(f"  - {e}")
        return 1

    print(f"✓ 版本号一致：手机 {pub_name}+{pub_code}（{tag_marker}）· "
          f"手环 RPK {watch_name}（versionCode {watch_code}）· "
          f"包名 {app_id}" + (f" · tag {args.tag}" if args.tag else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
