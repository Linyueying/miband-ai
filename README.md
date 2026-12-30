<p align="center">
  <img src="docs/bandai-logo.png" width="144" alt="BandAI Logo">
</p>

# BandAI · 小米手环助手

**下载手机端 v0.1.22（APK，按设备架构选一个）**

- **[ARM64（arm64-v8a，推荐大多数现代手机）](https://github.com/Linyueying/miband-ai/releases/download/v0.1.22/bandai-android-arm64-v8a-signed.apk)**
- **[ARM32（armeabi-v7a）](https://github.com/Linyueying/miband-ai/releases/download/v0.1.22/bandai-android-armeabi-v7a-signed.apk)**
- **[x86_64（对应设备或模拟器）](https://github.com/Linyueying/miband-ai/releases/download/v0.1.22/bandai-android-x86_64-signed.apk)**

**[下载手环端 v0.1.22（RPK）](https://github.com/Linyueying/miband-ai/releases/download/v0.1.22/com.yueying.mibandai.release.0.1.22-signed.rpk)**

首次使用请安装两端。v0.1.1 起不再提供通用 APK；每台手机只需下载一种架构的 APK，手环端仍只需一个 RPK。

[版本说明与全部附件](https://github.com/Linyueying/miband-ai/releases/tag/v0.1.22) · [旧版 v0.1.21](https://github.com/Linyueying/miband-ai/releases/tag/v0.1.21) · [旧版 v0.1.2](https://github.com/Linyueying/miband-ai/releases/tag/v0.1.2) · [旧版 v0.1.1](https://github.com/Linyueying/miband-ai/releases/tag/v0.1.1) · [旧版 v0.1.0（通用 APK）](https://github.com/Linyueying/miband-ai/releases/tag/v0.1.0) · [全部版本](https://github.com/Linyueying/miband-ai/releases)

在小米手环上提问和追问，Android 手机负责调用 AI 模型。手环无需单独联网。

[![手环界面预览](https://cdn.jsdelivr.net/gh/Linyueying/miband-ai@443d4384e61fcd848526233509e8e7ac3e9897c3/docs/screenshots/bandai-2.3.0-preview.png)](docs/screenshots/bandai-2.3.0-preview.png)

*手环端 v2.3.0 模拟预览* · [在 GitHub 查看原图](docs/screenshots/bandai-2.3.0-preview.png)

[![构建与测试](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml)
[![GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

[快速开始](#快速开始) · [使用技巧](#使用技巧) · [常见问题](#常见问题) · [工作原理](#工作原理) · [本地构建](#本地构建) · [参与贡献](#参与贡献)

## 快速开始

### 使用条件

| 项目 | 要求 |
| --- | --- |
| 手机 | Android 8.0（API 26）及以上，已安装小米运动健康并与手环配对 |
| 手环 | 面向小米手环 9 / 10 的胶囊屏设计。设备和固件需支持安装 Vela 快应用及第三方互联 |
| 模型服务 | 可用的 Chat Completions 兼容接口、模型 ID 和服务商要求的凭据 |

安装前请确认设备支持导入第三方 RPK。本版尚未完成手环真机验证。模型服务由用户自行配置，调用费用以服务商为准。

### 安装与首次对话

1. **安装手机端。** 若发布页有多个 APK，64 位 ARM 安卓系统选 `arm64-v8a`，32 位 ARM 安卓系统选 `armeabi-v7a`；`x86_64` 仅供对应系统或模拟器。不确定时用 `adb shell getprop ro.product.cpu.abilist` 查看第一项。在 Android 手机上打开下载的 APK，完成安装。进入小米运动健康，确认手环显示已连接。
2. **安装手环端。** 将下载的 RPK 通过设备支持的 Vela 快应用安装工具导入手环。安装后，在手环应用列表中找到 **BandAI**。
3. **配置模型。** 打开手机端 BandAI，点首页的 **添加供应商**，或进入 **设置 → 供应商**，再点 **+ 添加供应商**，填写下表中的信息。保存后选中该供应商。
4. **开始监听。** 回到手机端首页，点击 **开始监听**。看到“正在为手环代联网”后，在手环上打开 BandAI。
5. **发送第一条消息。** 点击手环上的 **点这里输入**，输入“用一句话介绍你自己”，点击 **发送**。收到回复即表示双端通信和模型请求都已打通。

| 供应商字段 | 填写方式 |
| --- | --- |
| 名称 | 自定义显示名称，便于切换供应商 |
| Base URL | 填写服务商给出的接口地址，例如 `https://api.example.com/v1`。也可直接填写完整的 `https://api.example.com/v1/chat/completions` |
| API Key | 填写该服务商签发的密钥，无须加 `Bearer` 前缀 |
| 模型 | 填写服务商提供的模型 ID，需支持 Chat Completions |

上表中的域名仅作示例。BandAI 会在基础地址后补上 `/chat/completions`。若供应商要求 `/v1`，请在地址中保留这一级路径。

## 使用技巧

- **快捷短语**　在手机端 **设置 → 快捷短语** 中添加常用问题。手环上点 **短语**，选中的文字会追加到草稿末尾，编辑后再发送。
- **多轮追问**　开启手机端 **设置 → 多轮上下文**，每个会话最多保留最近 10 轮上下文。
- **清屏与新对话**　**清屏** 只清除手环当前显示的消息。要开始新会话，请退出手环快应用再重新打开。
- **阅读长回答**　手环把长文本拆成多个可滚动的文字块。输入时草稿独立滚动，方便对照上文。

### 数据与隐私

手机端使用 API Key 向所配置的服务商发起请求，密钥不会下发到手环。请求内容可能包含问题、系统提示词和启用的历史上下文。

手机端的 **最近对话** 与 **多轮上下文** 分开管理，可在 **设置 → 清理对话数据** 中分别清空。关闭“记录最近对话”会停止新增记录，已有记录仍保留。分享配置时请选择 **隐藏 API Key 导出**，完整导出文件包含密钥。

## 常见问题

| 现象 | 建议操作 |
| --- | --- |
| 手机上打不开 RPK | RPK 用于安装到手环。手机应用安装包的扩展名是 `.apk` |
| 手环显示“等手机端”或“手机已断开” | 在小米运动健康确认配对状态，打开手机端 BandAI 并开始监听。仍未连接时查看 **设置 → 连接诊断**，检查设备连接和授权结果 |
| 手机锁屏后收不到回答 | 检查 BandAI 的 **设置 → 后台常驻**，并确认系统允许应用在后台运行 |
| 手环显示“手机端没配供应商” | 确认已保存并选中供应商，再点手机端首页的 **同步配置** |
| 已连接但模型报错 | 在手机端 **设置 → 用量与最近请求** 查看错误，核对接口路径、模型 ID、密钥和服务商额度 |
| 快捷短语没有更新 | 保持手环端打开，在手机端点击 **设置 → 同步配置到手环** |
| 无法覆盖安装或自编译后无法互联 | 核对两端包名、证书和版本号。自签名构建请成对安装。更换签名前先备份配置，卸载旧版可能清除本地数据 |

若诊断显示穿戴平台拒绝授权，请确认当前设备、固件和小米运动健康支持该应用的接入方式。双端证书一致仍需满足平台的授权要求。

## 工作原理

手环通过 Vela 的 `system.interconnect` 与手机端的小米 XMS Wearable SDK 1.4 通信。手机端通过 HTTP 接口调用模型。

```mermaid
sequenceDiagram
    participant W as 手环
    participant P as Android 手机
    participant M as 模型服务
    W->>P: hello（配置版本）
    P-->>W: hello_ack（就绪状态与配置更新）
    W->>P: chat_req（会话、请求 ID、问题、收件确认能力）
    P-->>W: chat_ack（已收到）
    P->>M: 问题、提示词和可选上下文
    M-->>P: 模型回复
    loop 每次发送一帧，丢失时补发当前帧
        P-->>W: chat_res（短回答或错误）或 res_part（长回答分片）
        W->>P: res_ack（请求 ID、确认序号）
    end
```

当前开发版支持[逐片确认和断线恢复](docs/protocol.md)。需要两端都更新才能启用。手环重连时沿用原会话和请求 ID（`rid`）补发未完成的问题。手机把答案存入发件箱，等手环确认收到后再移除。若回执丢失，手环对重复帧补回执，回答只显示一次。与旧版配对时沿用整包传输。

### 源码导航

| 路径 | 内容 |
| --- | --- |
| [app/lib](app/lib/) | Flutter 首页、设置、供应商编辑器与 Android 桥接 |
| [Android 原生层](app/android/app/src/main/java/com/yueying/bandai_clean/) | 穿戴连接、后台服务、模型请求、上下文和发件箱 |
| [watch/src/pages/index](watch/src/pages/index/) | 手环对话页、草稿、快捷短语与重连逻辑 |
| [watch/src/common/proto.js](watch/src/common/proto.js) | V2 消息格式、解析与文字分块 |
| [watch/src/components](watch/src/components/) | 输入法、通用按钮、ResonaUI 卡片和动效 |
| [app/test](app/test/) · [watch/test](watch/test/) | Flutter、JVM、手环协议与交互测试 |
| [tools](tools/) · [构建工作流](.github/workflows/build.yml) | SDK 获取、签名、构建与发布 |

## 本地构建

仅安装正式版的用户可以跳过本节。克隆项目后，请在仓库根目录使用 Bash 执行各组命令。

### 开发环境

准备 Git、JDK 17、Android SDK、Flutter stable（Dart 满足 [pubspec.yaml](app/pubspec.yaml) 的 `^3.13.7`）、Node.js 20、npm、OpenSSL、curl 和 unzip。配置好 `JAVA_HOME` 与 `ANDROID_SDK_ROOT`。

```bash
git clone https://github.com/Linyueying/miband-ai.git
cd miband-ai
```

### 首次配置签名

自行构建配套应用时，两端使用相同包名 `com.yueying.mibandai` 和同一套签名证书。首次构建且尚无签名材料时运行以下脚本。

```bash
bash tools/gen-signing-key.sh
```

脚本会生成 `~/.bandai-signing/`，并配置 `watch/sign/` 和 `app/android/bandai-keystore.properties`。请离线备份签名材料和口令，后续升级复用原证书。脚本输出包含口令，请勿公开日志。

### 构建手环端

```bash
(
  cd watch
  npm ci
  npm run release
)
```

产物位于 `watch/dist/*.rpk`。发布脚本已启用 JSC 字节码编译。更新手环版本时请递增 [manifest.json](watch/src/manifest.json) 中的 `versionCode`。

<details>
<summary>通过 ADB 安装到已连接的 Vela 调试设备</summary>

确认 ADB 目标为手环或 Vela 模拟器，且 `watch/dist/` 中只有一个待安装的 RPK。

```bash
adb push watch/dist/*.rpk /data/local/tmp/app.rpk
adb shell "pm install /data/local/tmp/app.rpk"
adb shell "am start com.yueying.mibandai"
```

</details>

### 构建手机端

```bash
bash tools/fetch-xms-sdk.sh
(
  cd app
  flutter pub get
  flutter build apk --release --split-per-abi
)
```

SDK 脚本从小米官方来源下载 AAR 并校验 SHA-256。三个独立 APK 位于 `app/build/app/outputs/flutter-apk/app-<abi>-release.apk`，架构为 `arm64-v8a`、`armeabi-v7a` 和 `x86_64`。GitHub 分发不使用 ABI 版本号偏移：三包保留同一项目 versionCode，后续更新继续递增。未配置签名时产生的未签名包仅供编译检查。

### 测试

```bash
node watch/test/proto.test.mjs
node watch/test/ui.test.mjs
(
  cd app
  flutter analyze --no-fatal-infos --no-fatal-warnings
  flutter test test/fixes_test.dart
)
bash app/test/jvm/run.sh
```

对话页、设置页和连通性弹窗的截图测试使用 Flutter 3.50.4 和 Noto Sans SC 常规字重。可用 FontTools 将 [Google Fonts 的 Noto Sans SC](https://github.com/google/fonts/tree/main/ofl/notosanssc) 可变字体导出为静态字体，然后在 `app/` 目录运行测试。

```bash
fonttools varLib.instancer 'NotoSansSC[wght].ttf' wght=400 -o /tmp/NotoSansSC-Regular.ttf
BANDAI_TEST_FONT=/tmp/NotoSansSC-Regular.ttf flutter test
```

未提供中文字体时，测试仍会检查组件行为，跳过截图比对。

手环交互测试使用模拟系统模块运行页面脚本。`bash app/test/jvm/run.sh` 还会调用 Node.js 20，在 Java 发件箱和真实手环页面脚本之间模拟 1,000 条长短回答，注入下行丢包、回执丢失和重复投递。测试使用虚拟时钟，不连接真实模型或蓝牙设备。

真机联调时请使用同一证书签名的两端，重点核对以下场景。

- 发送问题后断开蓝牙，待手机收到回答再恢复连接。检查手环只显示一条答案，手机不会因同一请求重发而再次调用模型。
- 接收长回答途中断开并重连，核对进度、中文、表情和结尾。若页面容量不足，手环应提示“仅显示回答末尾”。
- 在手机上快速停止、启动监听，再切换手环。确认旧设备的待发答案不会投递到新设备。
- 让手环息屏后恢复，检查超时消息、短语同步、键盘遮挡和长回答滚动。

### 自动构建与发布

[GitHub Actions](https://github.com/Linyueying/miband-ai/actions/workflows/build.yml) 在推送到 `main`、提交拉取请求、推送 `v*` 标签或手动触发时运行。常规构建产物保留 30 天。推送 `v*` 标签会触发双端 Release 上传。

<details>
<summary>维护者签名配置与发布检查</summary>

在仓库的 Actions Secrets 中配置以下值。请勿将密钥、私钥或签名配置提交到 Git。

| Secret | 用途 |
| --- | --- |
| `RPK_CERT_PEM`、`RPK_KEY_PEM` | 手环签名证书和私钥的 PEM 原文 |
| `BANDAI_KEYSTORE_B64` | 与手环证书配套的 Android keystore，使用 Base64 编码 |
| `BANDAI_KEYSTORE_PASS` | keystore 口令 |
| `BANDAI_KEYSTORE_ALIAS` | 密钥别名，默认为 `bandai` |

缺少签名材料时，常规 CI 可生成仅供编译检查的临时自签 RPK 或未签名 APK；正式标签发布直接失败。CI 核对每个 APK 的实际架构、包名、版本及签名证书；Release 只接收三个指定架构的正式签名 APK 和正式签名 RPK。打发布标签前同步本页顶部的版本号和下载链接。

```bash
for abi in arm64-v8a armeabi-v7a x86_64; do
  apksigner verify --print-certs "app/build/app/outputs/flutter-apk/app-$abi-release.apk"
done
openssl x509 -in watch/sign/release/certificate.pem -noout -fingerprint -sha256
```

</details>

## 参与贡献

- [提交问题](https://github.com/Linyueying/miband-ai/issues/new)时，请附上手机与手环型号、系统和固件版本、两端 BandAI 版本、复现步骤及脱敏后的诊断信息。
- [提交拉取请求](https://github.com/Linyueying/miband-ai/compare)时，请描述改动和验证结果。涉及界面的变更请附截图，并注明来自真机、模拟器或布局预览。

## 许可证与致谢

BandAI 使用 [GNU GPL v3.0](LICENSE) 许可证。感谢 [Vela_input_method](https://github.com/NEORUAA/Vela_input_method)、[ResonaUI](https://github.com/MingChengNetworkStudio/ResonaUI) 和 [Flutter Material](https://github.com/flutter/packages/tree/main/packages/material_ui)。第三方组件、修改说明和 SDK 来源见 [NOTICE.md](NOTICE.md)。

本项目由社区独立开发，与小米及模型服务商无隶属关系。相关商标归各自权利人所有。
