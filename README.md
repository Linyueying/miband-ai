# miband-ai（BandAI）

[![build](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml/badge.svg)](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

把大模型接进小米手环：在手环上打字、看回答，手机端做代理。手环只负责输入和显示，API Key 不出手机，不拼上下文，不存历史。

![手表端界面](docs/screenshots/rpk-2.0.1-快捷短语整屏.png)

## 当前版本

| 端 | 版本 | 说明 |
|---|---|---|
| 手机端 `app/` | bandai-clean **3.2.2+113**，构建标记 `clean-14` | 设置页底部显示“构建 clean-14” |
| 手表端 `watch/` | RPK **2.2.3**，versionCode **139**，顶栏标记 `c15` | `watch/src/manifest.json` |

这两个版本是一对，`更新.md`（2026-11-13）里记的当前正式搭配就是 clean-14 + 2.2.3。clean-14 只修了手机端 dock 切页闪现（两页用 `IndexedStack` 常驻，切页只换 index），没改双端协议；2.2.3 只修了手表端第二次对话打字时整屏上滚、输入被键盘遮住（草稿拆成独立的 `.draftbox`）。

## 它是怎么工作的

手环和手机通过小米穿戴的 `system.interconnect` 通道通信，包名必须完全一致，都是 `com.zpt.studio.bandai`。

```
手环                          手机
  │  chat_req {session, rid, text}   │
  │ ───────────────────────────────> │
  │  ① 查/建 session，带上最近 20 条历史
  │  ② 拼 system prompt，调供应商 API
  │  ③ 剥掉 reasoning，只回正文      │
  │ <─────────────────────────────── │
  │  chat_res {rid, text}            │
```

关键分工：

- **手环只发一句话**。不拼 system prompt，不带历史，不碰 API Key，断线重连、去重（rid 幂等）、快捷短语这些事也都在协议层处理，逻辑在 `watch/src/common/proto.js`，有单测。
- **手机端做全部业务**。供应商配置、system prompt、会话历史、思考档位、HTTP 请求、重试和发件箱都在手机端。默认供应商示例是 DeepSeek（`https://api.deepseek.com/v1/chat/completions`），在设置页里改，Key 只存在手机上。
- **每次进手环都是新会话**。启动换 session 号，不用手动清空。

这是 v2 链路。`docs/protocol.md` 记的是更早的 v1 注入版协议（手环发 `fetch_request`、手机只做哑代理），留着当历史备忘，不要按它写新代码。

## 目录

```
watch/                  手表端：Vela 快应用（rpk），跑在小米手环 9 / 10 上
  src/manifest.json     包名 / 版本 / features / designWidth（212）
  src/pages/index/      聊天页（index.ux，约 800 行）
  src/common/proto.js   v2 协议纯逻辑，可在 Node 里单测
  src/components/InputMethod/
                        自带拼音输入法：T9 / 26 键 / 全键盘 / 弧形 / 横屏，
                        词典 cn.txt、jp.txt，来自 NEORUAA/Vela_input_method（MIT）
  test/proto.test.mjs   协议单测
app/                    手机端：Flutter + Android
  lib/                  界面（home_page、settings_page、shell、kit、style）
                        + 桥接（bridge）+ 编辑器（editors）
  android/app/src/main/java/com/yueying/bandai_clean/
    MainActivity.java / XmsLink.java / LinkService.java / BootReceiver.java
    core/               ChatProxy（聊天代理 / 提示词注入）、ContextStore（会话历史）、
                        ConfigSync（配置下发）、ChatLog / RequestLog、
                        Jobs / Outbox（重试与发件箱）、WatchRouter、PromptInjector
  test/                 ui_test.dart、3 张界面金图、JVM 链路实测（test/jvm/）
tools/                  开发期脚本：字典生成、SDK 安装、模拟器截图
docs/                   protocol.md（v1 备忘）、真机截图
.github/workflows/      build.yml（见“自动构建”）
env.sh                  统一环境变量：ANDROID_SDK_ROOT / JAVA_HOME
```

## 快速开始

### 0. 环境

- JDK 17、Node 18+、Flutter（Dart SDK ^3.13.7）
- Android 命令行 SDK：`platforms;android-33` + `build-tools;35.0.0`，`tools/install-sdk.sh` 可以装
- Vela 快应用工具链：`aiot-toolkit` 2.x
- 改 `env.sh` 里的 `ANDROID_SDK_ROOT` / `JAVA_HOME`，然后 `source ./env.sh`

### 1. 手表端

```bash
cd watch && npm install
npm run build                 # aiot build --complete-feature --enable-jsc → dist/*.rpk
node test/proto.test.mjs      # 协议单测
```

`--enable-jsc` 不能省：不开时 `index.js` 可能超过 500KB，手环解包卡住。

装到手环：

```bash
adb push dist/*.rpk /data/local/tmp/app.rpk
adb shell "pm install /data/local/tmp/app.rpk"   # 成功回 onInstallResult: pkg(success 0)
adb shell "am start com.zpt.studio.bandai"
```

同一个 `versionName` + `versionCode` 装不上（Vela 静默跳过），每次迭代都要提 `versionCode`。

### 2. 手机端

先解决一个不在仓库里的东西：

**bandai-sdk.jar**：小米穿戴的 XMS 连接类（`com.xiaomi.xms.wearable.*`），从小米穿戴官方 App 的 dex 里提取，放到 `app/android/app/libs/`。仓库不带这部分字节码，没有它编不过，见下节。

然后：

```bash
cd app
flutter pub get
flutter build apk --release
```

签名配置放 `app/android/bandai-keystore.properties`（已 gitignore）：

```properties
storeFile=/绝对路径/your.keystore
password=口令
alias=别名
```

没有这个文件时构建的是未签名产物。

### 3. 链路单测（不用真机，JVM 直跑）

```bash
export BANDAI_SDK_JAR=/path/bandai-sdk.jar
bash app/test/jvm/run.sh
```

跑的是 `ChatProxy` + `Jobs` + `Outbox`：同 rid 重发只请求一次、请求中重发只补 ack、上下文按会话带全、503 自动重试、答案进发件箱。需要 `android.jar`（`source ./env.sh` 后一般在 SDK 里）和 `bandai-sdk.jar`，`org.json` 的 jar 会自动从 Maven 下载。

## 签名必须两端一致（最容易踩的坑）

小米穿戴用「包名 + 证书」认手表应用。手机 APK 与手表 rpk 证书不一致时，手环侧 `launchWearApp` 直接报 `AppNotInstalledException`，而且不会告诉你是签名问题。

- 一个 keystore，同时签 APK 和 rpk（rpk 用 `aiot release` 时会读项目里的证书）。
- 包名必须是 `com.zpt.studio.bandai`，换包名同样不行。
- 交付前核对三样：`apksigner verify --print-certs`、手环界面上的构建标记（手机端设置页底部的 `clean-14`、手表端顶栏的 `c15`）。

## 自动构建

`.github/workflows/build.yml`，push 到 main、打 `v*` tag 或手动触发都会跑：

| job | 做什么 | 需要什么 |
|---|---|---|
| `watch` | 协议单测 + `npm run release` 产 rpk，上传 artifact，打 tag 时发 Release | 无（无证书时用临时自签，产物只能自测） |
| `flutter-check` | `flutter analyze` + Dart 单测 | 无 |
| `apk` | 构建手机端 APK | `BANDAI_SDK_JAR_B64`，没配就跳过，job 仍是绿的 |

打 tag 发 Release：

```bash
git tag v2.2.4 && git push origin v2.2.4
```

产物按签名来源命名：`*-repo-signed.rpk`（仓库 secrets 里的证书）、`*-ci-selfsigned.rpk`（临时自签）。

### 可选 secrets

| secret | 用途 |
|---|---|
| `RPK_CERT_PEM` / `RPK_KEY_PEM` | rpk 签名证书与私钥（PEM 原文）。不配则用临时自签 |
| `BANDAI_SDK_JAR_B64` | 从官方 App 的 dex 抽出的 `bandai-sdk.jar`，base64。不配则跳过 APK 构建 |
| `BANDAI_KEYSTORE_B64` / `BANDAI_KEYSTORE_PASS` / `BANDAI_KEYSTORE_ALIAS` | APK 签名证书，base64 + 口令 + 别名。不配则 release 包不签名 |

证书必须 APK 与 rpk 用同一套，否则手环侧报 `AppNotInstalledException`。

## 界面金图

手机端 `app/test/ui_test.dart` 里有 3 个界面单测：聊天页收起、聊天页展开、连接测试通过。跑的时候会把界面渲染出来，跟 `app/test/goldens/` 里的 3 张标准截图（chat_collapsed、chat_expanded、conn_test_ok）逐像素比对，不一样就挂。

界面改了之后金图也要跟着换：

```bash
cd app
flutter test --update-goldens   # 重生成 3 张金图
flutter test                    # 不带参数再跑一遍，确认 3 个单测全过
```

注意两点：

- 生成完先用眼睛看一遍新图，确认画的是正常的聊天界面（不是空白或错乱的渲染）再提交；金图一提交，CI 就会按它比对。
- 生成环境要跟 CI 一致（Flutter stable 3.50.x；本机和 CI 都没有 `/opt/bandai-flutter/fonts` 里的思源黑体，所以金图里的中文会显示为色块，这是正常的）。如果在装了思源黑体的机器上重生成，金图里的中文是实字，到了 CI（没有该字体）反而比对不上。

## 仓库不包含什么

- 原厂手机 APK、原厂手表 rpk，以及它们的解包内容。
- 从原厂 dex 抽出的 `bandai-sdk.jar`。
- 任何证书、私钥、口令、API Key。

「小米」「米家」「Xiaomi」等名称仅用于说明互操作对象，相关商标归其权利人所有。

## 免责

仅供个人学习与自有设备上的互操作研究。使用前请自行确认符合小米穿戴相关服务条款与当地法律。作者不对设备变砖、账号异常、数据丢失或任何衍生后果负责。本项目与小米、DeepSeek 及其他供应商无任何关联。

## 致谢

- [NEORUAA/Vela_input_method](https://github.com/NEORUAA/Vela_input_method)（MIT）——手表端输入法组件，仓库内保留其 LICENSE。

## License

GPL-3.0。见 [LICENSE](LICENSE)。
