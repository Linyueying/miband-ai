# NOTICE

## 本项目

miband-ai（BandAI）——小米手环上的 AI 聊天客户端，双端独立实现（包名 `com.yueying.mibandai`）。
Copyright (C) 2026 Linyueying. Licensed under GPL-3.0 (see LICENSE).

## 第三方组件与公开依赖

### ResonaUI

手环端 `watch/src/components/ResonaUI/` 按需移植自
[ResonaUI](https://github.com/MingChengNetworkStudio/ResonaUI/tree/7c050516d92704e111d070a7131cd74c84075f91/src/common/css)
的 `list.css` 和 `loading.css`。版权归 B4QAQ@MCNS 所有，原始 MIT 许可见
[LICENSE](watch/src/components/ResonaUI/LICENSE)。
BandAI 精简了样式，按 212 设计宽度调整卡片、字号、旋转提示和短语列表入场动画。
通信、存储和输入法继续使用 BandAI 现有实现。

### Vela_input_method

`watch/src/components/InputMethod/` 来自
https://github.com/NEORUAA/Vela_input_method
Licensed under the MIT License（该目录内 LICENSE 为其原文）。
本仓库对其做的修改：关闭词库分片加载，候选只出单字；键位与尺寸按 212×520 调整。

### Flutter Material

手机端使用 Flutter 官方 [Material UI](https://github.com/flutter/packages/tree/main/packages/material_ui) 实现 Material 3 界面。该组件库采用 BSD 3-Clause 许可证。

### 小米穿戴通信 SDK（xms-wearable-lib）

手机端通过 `tools/fetch-xms-sdk.sh` 从小米 Vela 官方公开文档 CDN 下载并校验原版
`xms-wearable-lib_1.4_release.aar`（文档页：https://iot.mi.com/vela/quickapp/zh/features/network/interconnect.html）。
该二进制文件不随本仓库分发，其版权归小米所有。

## 不包含的内容

本仓库不含任何第三方 APK、rpk、提取字节码、私钥、证书或 API Key。「小米」「米家」「Xiaomi」等名称仅用于说明互操作对象，相关商标归其权利人所有。
