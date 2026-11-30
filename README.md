# miband-ai（BandAI）

[![build](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml/badge.svg)](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/Linyueying/miband-ai)](https://github.com/Linyueying/miband-ai/releases)

把大模型接进小米手环：手环上打字、看回答，手机端做代理。手环不碰 API Key，不拼上下文，只负责输入和显示。

![手表端界面](docs/screenshots/rpk-2.0.1-快捷短语整屏.png)

> 项目原名 BandAI，是买的第三方同步器在重装后因「rpk 设备码绑定 + 旧密码失效」不可用之后，自己重写的双端实现。仓库里是从零写的源码，不含任何原厂 APK、rpk、素材或证书。

## 它是什么

- **手表端**：一个 Vela 快应用（rpk），跑在小米手环 9/10 上，自带拼音输入法、快捷短语、多轮对话。
- **手机端**：Flutter App（`com.zpt.studio.bandai`），自带 UI（基于 prism_ui），不依赖任何第三方 App。

两端通过小米穿戴的 `system.interconnect` 通道通信，包名必须完全一致。

## 为什么手环只发一句话

早期版本（≤1.5.30）把手环当哑终端：手环自己拼 system prompt、拼历史、带上 API Key 发完整 messages，手机端只转发。问题是 BLE 单帧有大小限制，长对话要砍字；Key 存在手环 storage 里；上下文只活在手表内存。

v2 全部搬到手机端：

| | v1 | v2 |
|---|---|---|
| 手环发出 | `fetch_request{url,headers,data}`，data 是完整 messages | `{"type":"chat_req","session":"s…","rid":"…","text":"这一句"}` |
| API Key | 下发到手表并落盘 | **不出手机** |
| 多轮历史 | 手表内存 12/20 条、6000 字符预算 | 手机端按 session 存 20 条 |
| system prompt / 供应商 / 短语 | 手环自己拼 | 手机端推送 |
| 回包 | 原始 JSON 让手环解析 | 手机端剥掉 reasoning 只回正文 |
| 冷启动 | 清 storage | 每次启动换 session 号，天然新会话 |

代价是手机端要自己写一套，好处是手环侧只剩 ~800 行 UI 代码，协议可单测。

## 目录

```
watch/                 手表端 rpk（Vela 快应用，原创）
  src/manifest.json    包名/版本/features/designWidth
  src/pages/index/     聊天页 + 内联键盘
  src/common/proto.js  v2 协议纯逻辑（可在 node 里单测）
  src/components/      输入法组件（来自 NEORUAA/Vela_input_method，MIT）
  test/proto.test.mjs  协议单测
app/                   手机端（Flutter，原创）
  lib/                 UI + 桥接 + 会话/上下文
  android/app/src/main/java/com/yueying/bandai_clean/   XMS 连接、收发、发件箱
  test/jvm/            链路稳定性实测（JVM 直跑，不用真机）
tools/                 开发期脚本（字典生成、模拟器截图、SDK 安装）
docs/protocol.md       双端消息协议备忘
```

## 快速开始

### 0. 环境

- JDK 17、Node 18+、Android 命令行 SDK（`platforms;android-33` + `build-tools;35.0.0`）
- `tools/install-sdk.sh` 可以装 SDK 组件
- Vela 快应用工具链：`aiot-toolkit` 2.x（watch/ 里 `npm i`）
- 改 `env.sh` 里的 `ANDROID_SDK_ROOT` / `JAVA_HOME`

### 1. 手表端

```bash
source ./env.sh
cd watch && npm install
npm run build                 # aiot build --complete-feature --enable-jsc → dist/*.rpk
node --test test/                  # 或 node test/proto.test.mjs，校验协议纯逻辑
```

`--enable-jsc` 不能省：不开时 `index.js` 可能 500KB+，手环解包卡住、AstroBox 报 `install result message missing`。

安装（真机/模拟器都行）：

```bash
adb push dist/*.rpk /data/local/tmp/app.rpk
adb shell "pm install /data/local/tmp/app.rpk"      # 成功回 onInstallResult: pkg(success 0)
adb shell "am start com.zpt.studio.bandai"
```

同 `versionName`+`versionCode` 装不上（Vela 静默跳过），每次迭代都要提 `versionCode`。

### 2. 手机端（Flutter）

编译前需要一个 `bandai-sdk.jar`：从小米穿戴官方 App 的 dex 里提取的 XMS 连接类
（`com.xiaomi.xms.wearable.*`），放到 `app/android/app/libs/`。仓库不携带这部分字节码。

```bash
git clone https://github.com/chen08209/prism_ui.git prism_ui     # 与 miband-ai 同级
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

没有这个文件时会构建未签名产物。

链路单测（无需手机，JVM 直跑）：

```bash
export BANDAI_SDK_JAR=/path/bandai-sdk.jar
bash app/test/jvm/run.sh
```

## 签名必须两端一致（最容易踩的坑）

小米穿戴用「包名 + 证书」认手表应用。手机 APK 与手表 rpk 证书不一致时，手表侧 `launchWearApp` 直接 `AppNotInstalledException`，且不会告诉你是签名问题。

- 一个 keystore，同时签 APK 和 rpk（rpk 用 `aiot release` 时会读项目里的证书）。
- 包名必须是 `com.zpt.studio.bandai`，换包名同样不行。
- 交付前核对三样：`apksigner verify --print-certs`、`aapt dump badging | grep package:`、手环界面上的构建标记。

## 模拟器验证（可选）

```bash
bash tools/make-vvd.js        # 建 212x520 的 VVD（手环 10 物理尺寸 1:1）
bash tools/vela-shot.sh 6 2   # 构建 → 起模拟器 → 连拍截图 → OCR
```

两个已知现象：

- `aiot start` 装完包、拉起应用后常报 `Start <pkg> timeout` 并 `ERR_UNHANDLED_REJECTION` 退出。那是调试握手超时，**应用已经启动、qemu 还活着**。脚本不看它的退出码，用 `adb devices` + `pm list packages` 判断就绪。
- 模拟器只重绘首帧：启动后靠定时器改的状态截不到；两张相隔几秒的截图可能字节完全相同。验状态请用真机，或把该状态做成启动时初值。

## Vela 平台的坑（改代码前先看）

1. `<import>` 必须是 `<template>` 的同级兄弟，不能写在里面（`UxLoader: There are 2 children`）。
2. 自定义组件里的 `text` 子节点不渲染，字就是不出现；键盘类组件直接内联进页面。
3. 选择器只支持 class / id / 标签，不支持后代、伪类。
4. `@keyframes` 真机不执行，动画只能 `setInterval` + 数组整体替换 + inline style 插值。
5. `scroll` 默认是**横排**（row），要竖排必须写 `flex-direction: column`，否则消息排到屏幕外、只看得到第一条。
6. `scroll-top` 属性实测不生效，滚到底用 `$element('list').scrollTo({top: 99999, behavior:'instant'})`。
7. import 的具名函数不会挂到组件实例上（`this.foo` 是 `undefined`），要么直接调用，要么包装成方法。
8. 数组 `push` 不触发渲染，用 `this.list = this.list.concat(x)`。
9. 输入法组件根节点 class 是 `.page`（`position:absolute;bottom:0`），会污染页面根节点——自己页面的根节点要换个名字。

## 自动构建

GitHub Actions 在 `.github/workflows/build.yml`，push 到 main、打 `v*` tag 或手动触发都会跑：

| job | 做什么 | 需要什么 |
|---|---|---|
| `watch` | `npm run release` 产出 rpk，跑协议单测，上传 artifact | 无（无证书时用临时自签） |
| `flutter-check` | `flutter analyze` + Dart 单测（golden 允许失败） | 无 |
| `apk` | 构建手机端 APK | `BANDAI_SDK_JAR_B64`，没配就跳过 |

> **为什么 `apk` 默认跳过**：`XmsLink.java` 直接 import 了 `com.xiaomi.xms.wearable.*`（认证、消息、节点 API），这些类只存在于官方 App 的 dex 里。本仓库不能携带原厂字节码，所以没有 `bandai-sdk.jar` 时任何 clone 都编不过，CI 也编不过——这不是权限问题，是缺件。把该 jar 以 base64 存进 `BANDAI_SDK_JAR_B64` 即可让 CI 出 APK。

打 tag 会自动建 Release 并附上产物：

```bash
git tag v2.2.4 && git push origin v2.2.4
```

产物按签名来源命名：`*-repo-signed.rpk`（用仓库 secrets 里的证书）、`*-ci-selfsigned.rpk`（未配证书时的临时自签）。

### 可选 secrets

| secret | 用途 |
|---|---|
| `RPK_CERT_PEM` / `RPK_KEY_PEM` | rpk 签名证书与私钥（PEM 原文）。不配则用临时自签证书，产物只能自测 |
| `BANDAI_SDK_JAR_B64` | 从官方 App 的 dex 抽出的 `bandai-sdk.jar`，base64。不配则跳过 APK 构建 |
| `BANDAI_KEYSTORE_B64` / `BANDAI_KEYSTORE_PASS` / `BANDAI_KEYSTORE_ALIAS` | APK 签名证书，base64 + 口令 + 别名。不配则 release 包不签名 |

> 证书必须 APK 与 rpk 用同一套，否则手环侧报 `AppNotInstalledException`，详见上一节。

### 本地复现 CI

```bash
cd watch && npm install && npm run release     # 与 watch job 等价
```

## Release 附件

| 文件 | 内容 | 说明 |
|---|---|---|
| `bandai-watch-*.rpk` | 手表端 | 作者证书签名，与 `bandai-clean-*.apk` 配套 |
| `com.zpt.studio.bandai.release.*-ci-selfsigned.rpk` | 手表端 | CI 构建，自签，仅验证链路 |
| `bandai-clean-*-release-signed.apk` | 手机端 | 19.4 MB，Flutter 构建，作者证书签名 |

> APK 编译时链接了从**官方 App** 提取的 XMS 类（`com.xiaomi.xms.wearable.*`）。这部分字节码不在源码里，也不随源码分发；APK 仅供个人设备自测，勿二次分发或商用。

## 仓库不包含什么

- 原厂手机 APK、原厂手表 rpk，以及它们的解包内容（包括输入法键位图和词库）。
- 从原厂 dex 抽出的 `bandai-sdk.jar`。
- 任何证书、私钥、口令、API Key。

## 免责

仅供个人学习与自有设备上的互操作研究。使用前请自行确认符合小米穿戴相关服务条款与当地法律。作者不对设备变砖、账号异常、数据丢失或任何衍生后果负责。本项目与小米、DeepSeek 及其他供应商无任何关联，不使用其商标与素材。

## 致谢

- [NEORUAA/Vela_input_method](https://github.com/NEORUAA/Vela_input_method)（MIT）—— 手表端输入法组件，仓库内保留其 LICENSE。
- [chen08209/prism_ui](https://github.com/chen08209/prism_ui) —— 手机端的 UI 库，未内置，按上文 clone 使用。

## License

GPL-3.0。见 [LICENSE](LICENSE)。
