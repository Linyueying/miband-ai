# miband-ai（BandAI）

[![build](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml/badge.svg)](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

把大模型接进小米手环：在手环上打字、看回答，手机端做代理。手环只负责输入和显示，API Key 不出手机，不拼上下文，不存历史。

![BandAI 首页、对话和快捷短语](docs/screenshots/bandai-2.3.0-preview.png)

手环端 2.3.0 界面预览。使用页面模板、样式和示例数据在浏览器中模拟 212 × 520 胶囊屏，实际字体和折行以设备为准。

## 当前版本

| 端 | 包名 | 版本 | 说明 |
|---|---|---|---|
| 手机端 `app/` | `com.yueying.mibandai` | **3.2.2+113**，构建标记 `clean-14` | Flutter + Android，直连小米官方 XMS Wearable SDK 1.4 |
| 手表端 `watch/` | `com.yueying.mibandai` | RPK **2.3.0**，versionCode **140**，空屏标记 `c16` | 小米 Vela 快应用（`watch/src/manifest.json`） |

## 它是怎么工作的

手环和手机通过小米穿戴的 `system.interconnect` 通道通信，两端包名与签名证书必须完全一致（默认均为 `com.yueying.mibandai`）。

```
手环                          手机
  │  chat_req {session, rid, text}   │
  │ ───────────────────────────────> │
  │  ① 查/建 session，带上最近 20 条历史
  │  ② 拼 system prompt，调供应商 API
  │  ③ 剥掉 reasoning，只回正文
  │ <─────────────────────────────── │
  │  chat_res {rid, text}            │
```

关键分工：

- **手环只发一句话**。不拼 system prompt，不带历史，不碰 API Key；断线重连、去重（`rid` 幂等）、快捷短语本地缓存都在协议层处理，纯逻辑在 `watch/src/common/proto.js`，有单测。
- **手机端做全部业务**。供应商配置、system prompt、会话历史、思考档位、HTTP 请求、重试与下行发件箱都在手机端；API Key 只留在手机端（导出配置时支持隐藏 Key 脱敏）。
- **每次进手环都是新会话**。退出快应用重进自动换 session 号，无需手动清空。

## 目录

```
watch/                  手表端：Vela 快应用（rpk），跑在小米手环 9 / 10 上
  src/manifest.json     包名 / 版本 / features / designWidth（212）
  src/pages/index/      聊天页（index.ux）
  src/common/proto.js   v2 协议与折行分块纯逻辑（Node 可单测）
  src/components/BandButton.ux  带按压反馈的通用按钮
  src/components/ResonaUI/      按胶囊屏调整的卡片与动效（MIT，见 NOTICE.md）
  src/components/InputMethod/
                        自带拼音输入法，来自 NEORUAA/Vela_input_method（MIT）
  test/proto.test.mjs   协议单测
  test/ui.test.mjs      页面与按钮交互回归
app/                    手机端：Flutter + Android
  lib/                  界面（home_page、settings_page、shell、kit、style）
                        + 桥接（bridge）+ 编辑器（editors）
  android/app/src/main/java/com/yueying/bandai_clean/
    MainActivity.java / XmsLink.java / LinkService.java / BootReceiver.java
    core/               ChatProxy / ContextStore / ConfigSync / ChatLog /
                        RequestLog / Jobs / Outbox / WatchRouter
  test/                 fixes_test.dart、ui_test.dart、JVM 链路实测（test/jvm/）
tools/                  构建与开发辅助脚本：
                        fetch-xms-sdk.sh（拉取小米官方 SDK AAR）
                        gen-signing-key.sh（一键生成两端同源证书）
                        build-dict.js / install-sdk.sh / emu-*.sh
docs/                   protocol.md（早期 v1 历史备忘）、真机截图
.github/workflows/      build.yml（双端自动测试与发布）
env.sh                  环境变量模板：ANDROID_SDK_ROOT / JAVA_HOME
```

## 快速开始（完全独立构建）

### 0. 环境准备

- JDK 17、Node 18+、Flutter（Dart SDK ^3.13.7）、`openssl`、`unzip`
- Android 命令行 SDK（可用 `tools/install-sdk.sh` 安装）
- `source ./env.sh`（或确保 `ANDROID_SDK_ROOT` / `JAVA_HOME` 已配置）

### 1. 生成你自己的两端同源证书（首次执行）

```bash
bash tools/gen-signing-key.sh
```

脚本会生成一套全新的 RSA 2048 证书，并自动配置到两端（全部已被 `.gitignore` 忽略，不会提交到 Git）：

- 手机端：`~/.bandai-signing/bandai.keystore` + `app/android/bandai-keystore.properties`
- 手表端：`watch/sign/{,release/,debug/}{certificate,private}.pem`

> 请务必离线备份 `~/.bandai-signing/`，以后覆盖升级需要继续使用同一套证书。

### 2. 构建手表端 RPK

```bash
cd watch
npm install
node test/proto.test.mjs      # 协议单测
npm run release               # aiot release --complete-feature --enable-jsc → dist/*.rpk
```

`--enable-jsc` 不能省：不开时 `index.js` 可能超过 500KB，手环解包会卡住。

安装到手环：

```bash
adb push dist/*.rpk /data/local/tmp/app.rpk
adb shell "pm install /data/local/tmp/app.rpk"   # 成功回 onInstallResult: pkg(success 0)
adb shell "am start com.yueying.mibandai"
```

同一个 `versionName` + `versionCode` 无法覆盖安装（Vela 会静默跳过），每次迭代都需要递增 `watch/src/manifest.json` 的 `versionCode`。

### 3. 拉取小米官方 SDK 并构建手机端 APK

`prism_ui` 已在 `app/pubspec.yaml` 通过 Git 锁定版本自动拉取；小米穿戴 SDK 使用小米 Vela 官方公开文档分发的原版 `xms-wearable-lib_1.4_release.aar`（脚本会自动校验 SHA-256）：

```bash
bash tools/fetch-xms-sdk.sh
cd app
flutter pub get
flutter build apk --release
```

产物位于 `app/build/app/outputs/flutter-apk/app-release.apk`。未配置 `app/android/bandai-keystore.properties` 时也能编译（产出未签名包，仅作编译验证）。

### 4. 运行自动化测试

```bash
# 手表端协议与排版单测
node watch/test/proto.test.mjs
node watch/test/ui.test.mjs

# 手机端 Flutter 静态检查与单测
cd app && flutter analyze --no-fatal-infos --no-fatal-warnings && flutter test test/fixes_test.dart

# 手机端 Java 核心链路单测（JVM 直跑，自动使用小米官方 AAR）
bash app/test/jvm/run.sh
```

## 签名与包名须知

小米穿戴用「包名 + 证书」匹配手机 App 与手环快应用：

- **两端必须同包名、同证书**：包名已在 `app/android/app/build.gradle.kts` 与 `watch/src/manifest.json` 统一为 `com.yueying.mibandai`。如需改名，两端必须同步修改。
- **换证书 / 换包名需先卸载旧版**：安装前先卸载手机与手环上先前不同证书的旧版本。
- **交付前复核指纹**：
  ```bash
  apksigner verify --print-certs app/build/app/outputs/flutter-apk/app-release.apk
  openssl x509 -in watch/sign/release/certificate.pem -noout -fingerprint -sha256
  ```
- **关于小米运动健康鉴权**：如果官方正式版小米运动健康拦截了未审核的第三方包名/证书（表现为 `requestPermission` 失败或消息不通），正式公开发行需向小米穿戴开放平台申请接入并登记包名与证书指纹；个人自有设备调试需借助调试版小米运动健康或相应调试环境。

## 自动构建与发布（GitHub Actions）

`.github/workflows/build.yml` 在 push 到 `main`、PR、打 `v*` tag 或手动触发时自动运行：

| job | 做什么 | 所需 secrets |
|---|---|---|
| `watch` | 协议单测 + `npm run release` 产 RPK，校验签名块，打 tag 时发布 Release | 可选：`RPK_CERT_PEM` / `RPK_KEY_PEM`（未配则用临时自签） |
| `flutter-check` | `flutter analyze` + `fixes_test.dart` + 拉取官方 AAR 跑 JVM 链路单测 | 无 |
| `apk` | 自动拉取小米官方 AAR + 构建 APK + 校验双端证书指纹一致，打 tag 时发布 Release | 可选：`BANDAI_KEYSTORE_B64` / `BANDAI_KEYSTORE_PASS` / `BANDAI_KEYSTORE_ALIAS` |

配置好你的签名 secrets 后，打 tag 即可一键独立发布双端产物：

```bash
git tag v2.2.4 && git push origin v2.2.4
```

### 发布用 Secrets（运行 `tools/gen-signing-key.sh` 后按提示填入）

| secret | 用途 |
|---|---|
| `RPK_CERT_PEM` / `RPK_KEY_PEM` | 手表端 RPK 签名证书与私钥（PEM 原文） |
| `BANDAI_KEYSTORE_B64` | 手机端 APK 签名 keystore 的 base64（必须与 `RPK_CERT_PEM` 同源） |
| `BANDAI_KEYSTORE_PASS` | keystore 口令 |
| `BANDAI_KEYSTORE_ALIAS` | key alias（默认 `bandai`） |

CI 在同时检测到 `BANDAI_KEYSTORE_B64` 与 `RPK_CERT_PEM` 时会自动比对两端 SHA-256 指纹，不一致会直接中止构建，避免发出不配对的产物。

## 仓库不包含什么

- 任何第三方 APK、rpk 或从中提取的字节码。
- 小米官方 `xms-wearable-lib_1.4_release.aar` 二进制（由 `tools/fetch-xms-sdk.sh` 按需从小米官方 CDN 拉取）。
- 任何证书、私钥、口令、API Key。

「小米」「米家」「Xiaomi」等名称仅用于说明互操作对象，相关商标归其权利人所有。

## 免责

仅供个人学习与自有设备上的互操作研究。使用前请自行确认符合小米穿戴相关服务条款与当地法律。作者不对设备变砖、账号异常、数据丢失或任何衍生后果负责。本项目与小米、DeepSeek 及其他供应商无任何关联。

## 致谢

- [NEORUAA/Vela_input_method](https://github.com/NEORUAA/Vela_input_method)（MIT）——手表端输入法组件，仓库内保留其 LICENSE。
- [chen08209/prism_ui](https://github.com/chen08209/prism_ui)——手机端 UI 库。

## License

GPL-3.0。见 [LICENSE](LICENSE)。
