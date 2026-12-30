# BandAI 双端协议（v2）

手环是薄客户端：只发「这一句」，负责输入和显示。手机端是厚服务端：供应商配置、
system prompt、会话历史、思考档位、HTTP 请求全部在手机端完成。
**API Key、baseUrl、system prompt 永不下发手环**，手环也拿不到思考过程
（reasoning 在手机端剥掉，只回正文）。

实现位置：手环端纯逻辑 `watch/src/common/proto.js`（可单测），
手机端分发 `core/WatchRouter.java`，业务 `core/ChatProxy.java`，
配置同步 `core/ConfigSync.java`，幂等账本 `core/Jobs.java`，发件箱 `core/Outbox.java`，
分帧 `core/ReplyFrames.java`，SDK 调用与发送队列 `XmsDriver.java`、`XmsSender.java`。

## 通道

`system.interconnect`（manifest features 必须声明），两端包名与签名证书必须完全一致。

```js
import interconnect from '@system.interconnect'
const c = interconnect.instance()
c.getReadyState({ success: d => d.status === 1, fail: () => {} })  // 1 连接 / 2 断开
c.onmessage = d => JSON.parse(d.data)                              // d.data 通常是字符串
c.onopen / c.onclose / c.onerror                                   // onerror.code: 1001 手机 App 未装, 1006 断开
c.send({ data: {...} })
```

## 消息

箭头 → 是手环发给手机，← 是手机发给手环。

### 握手与配置同步（chips 缓存）

```
→ {"type":"hello","cfg":"1a2b3c4d"}        cfg = 手环本地缓存的配置版本号，没有缓存就不带这个字段
← {"type":"hello_ack","ready":true,"provider":"DeepSeek","think":"high",
   "build":"clean-14","cfg":"1a2b3c4d","chips":["讲个笑话", …]}
← {"type":"hello_ack","ready":true,"provider":"DeepSeek","think":"high",
   "build":"clean-14","cfg":"1a2b3c4d","same":true}
```

- `cfg` 是手机端对「chips 原文 + 默认供应商名 + think + 构建标记」算的 FNV-1a 哈希
  （8 位小写十六进制，见 `ConfigSync.cfgOf`），进程重启前后算出来一样。
- 手环带来的 `cfg` 与手机端一致 → 回包带 `"same":true` 且**不带 `chips` 字段**，
  手环继续用本地缓存。新版将短语及版本一起写入 `system.storage` 的 `chips_v2`，升级后首次握手会重新同步。
- 不一致或没带 → 回包带 `chips`（可能为空数组，但字段一定在），手环覆盖缓存并落盘。
  区分「没带 chips 字段」（别动缓存）和「带了空数组」（清空缓存）是协议的一部分。
- `ready` 表示手机端是否已配好默认供应商；`provider` / `think` / `build` 只用于手环显示。
- 手环进页面和链路重连（onopen）时都发 `hello`。

### 提问与回执

手环在每次提问中声明 `delivery: 1`。这个字段仅对当前请求生效，首个问题不必等待握手完成。以下是一次短回答的完整交互。

```text
→ {"type":"chat_req","session":"s1","rid":"s1-3-123","delivery":1,"text":"你好"}
← {"type":"chat_ack","rid":"s1-3-123"}
← {"type":"chat_res","rid":"s1-3-123","delivery":1,"ok":true,"code":200,"provider":"DeepSeek","text":"你好！"}
→ {"type":"res_ack","rid":"s1-3-123","next":1}
```

- `chat_ack` 表示手机已接单。`res_ack` 表示手环已收妥对应的回答或分片。失败回答也要确认，包含 `ok: false`、`code` 和 `msg`。
- 手环保留当前页面内的会话，重连和重试沿用原 `session` 和 `rid`。退出快应用再打开会启动新会话。只有当前待答的请求能更新页面。最近 40 条已处理回答可重复确认，避免回执丢失造成重复显示。
- 新手机只为带有 `delivery: 1` 且 `rid` 满足 `[a-zA-Z0-9._-]{1,96}` 的请求发送需要回执的帧。旧手环按原协议接收整包，SDK 成功后移出发件箱。旧手机忽略新字段，新手环仍接受匹配 `rid` 的普通整包，无须回执。无 `rid` 的旧提问仍按 4 秒窗口去重。
- 手机按设备和会话核对 `rid`，只允许同一来源重放。任务运行中补发 `chat_ack`，完成后重放原结果。账本最多 24 条，已结束的任务最多保留 3 小时，同时最多处理 4 个模型请求。手机进程重启后若无法确认旧请求的结果，会报告中断，等用户决定是否再次提问。升级前没有记录来源设备的旧答案不会主动转发。

### 长回答分片

手机把原 `chat_res` 序列化为 JSON 字符串，按 Unicode 码点切分，计入外层 JSON 的转义和 UTF-8 字节开销。下面用两个很小的片段示意。实际发送时，带回执的单帧以 1,800 字节为上限。这个值是应用的保守预算，未针对所有固件验证。

```text
← {"type":"res_part","rid":"s1-3-123","i":0,"n":2,"data":"{\"type\":\"chat_res\",\"rid\":\"s1-3-123\","}
→ {"type":"res_ack","rid":"s1-3-123","next":1}
← {"type":"res_part","rid":"s1-3-123","i":1,"n":2,"data":"\"ok\":true,\"text\":\"你好！\"}"}
→ {"type":"res_ack","rid":"s1-3-123","next":2}
```

- `i` 从 0 开始，`n` 为总片数。手机每次只发一片，收到同一设备、同一 `rid`、`next = i + 1` 的回执再前进。手环按序追加，重复片只补对应回执。乱序、超限、内容冲突、无法还原的尾片不会推进进度。最后一片要等整包解析、请求匹配和页面处理完成再确认。
- 原始 JSON 最多 65,536 个 UTF-16 代码单元，最多 128 片。超限返回明确错误。页面渲染仍受块数和总高度限制，若本条开头被裁掉，状态行会提示“仅显示回答末尾”。
- 手机发件箱保留最近 8 条，最长 3 小时。入箱、失败、出箱和每 8 片进度写入本地。重启后可能从较早的检查点回放，手环可重复确认。手环只在当前页面内保留接收进度。

### 超时和恢复

| 环节 | 处理方式 |
| --- | --- |
| 手环探测 | 4 秒无回调则结束本次查询并尝试握手。断连后从 1 秒逐步退避，有待答时最长 8 秒，空闲时最长 30 秒 |
| 提问重发 | 未收确认时先等 6 秒，多次失败后间隔 15 秒。收到确认或分片后，连续 20 秒无进展才请求重放。重连可提早补投，每条最多发送 24 次 |
| 手机端 AI 请求 | 一次提问的全部 HTTP 尝试最多等待 150 秒，超时释放任务并尽力取消连接，同一 rid 重放中断回执，不自动再次请求供应商。 |
| 等待回答 | 初始上限 180 秒，每个新片为后续接收至少留出 45 秒，总计最多 360 秒。重复片不续期 |
| 手机发送 | 同时只向 SDK 提交一帧，队列上限 16 帧。单次 SDK 调用最多 4 秒，传输故障最多额外重试 2 次，含排队总计最多 15 秒 |
| 等待收件确认 | SDK 成功后仍等手环回执。首次等 3.5 秒，之后按 7、14、28、30 秒退避，每片最多 8 次发件箱尝试。手环重新提问可缩短长退避 |
| 设备切换 | 保持原有在线设备，换设备时清理旧注册和发送队列，迟到回调不能恢复旧监听。注销超时为未知状态，同一设备等待确认而不是假装已注销；收到确定失败后延迟重试注销，另一个设备仍可接管。静默时每 2 分钟向手机 SDK 查询设备列表 |

### 控制与探活

```
→ {"type":"ctx_clear","session":"s1712…"}   清掉该会话在手机端的历史；手机回一帧 hello_ack 刷新状态
← {"type":"phone_ping","t":1712…}           手机端链路体检探活
→ {"type":"pong","t":1712…}                 手环回音
→ {"type":"ping","rid":"…"}                 手环主动探活
← {"type":"pong","rid":"…","t":1712…}
```

- `ctx_clear` 只在用户点「清空对话」时发，别用于握手，否则每次进页面就抹历史。
- 配置落 `system.storage`，rpk 里**不要硬编码任何远程配置地址**。

## UI 硬规则（手表 10，212×520，designWidth 212）

- 动画只用 JS 逐帧（`setInterval` 50–60ms + 数组整体替换 + inline style 插值）；`@keyframes` 真机不执行。
- `scroll` 内的 text 可能不渲染；小屏优先纵向流 + `width:100%` + `lines` 截断。
- 回调 / `setInterval` / `send` 回调里的 `this` 不是组件实例，先 `const self = this`。
- 数组 `push` 不触发渲染，要 `this.list = this.list.slice().concat(x)`。
- 选择器只支持 class / id / 标签，不支持后代、伪类。
- 状态行常显（`已连接/已发送/思考中/失败(code)`），这是唯一调试面；构建标记 `· bNN` 放标题副标题。
