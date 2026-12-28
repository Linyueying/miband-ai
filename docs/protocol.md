# BandAI 双端协议（v2）

手环是薄客户端：只发「这一句」，负责输入和显示。手机端是厚服务端：供应商配置、
system prompt、会话历史、思考档位、HTTP 请求全部在手机端完成。
**API Key、baseUrl、system prompt 永不下发手环**，手环也拿不到思考过程
（reasoning 在手机端剥掉，只回正文）。

实现位置：手环端纯逻辑 `watch/src/common/proto.js`（可单测），
手机端分发 `core/WatchRouter.java`，业务 `core/ChatProxy.java`，
配置同步 `core/ConfigSync.java`，幂等账本 `core/Jobs.java`，发件箱 `core/Outbox.java`。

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
  手环继续用本地缓存（`system.storage` 的 `chips` / `chips_cfg`），省 BLE 带宽。
- 不一致或没带 → 回包带 `chips`（可能为空数组，但字段一定在），手环覆盖缓存并落盘。
  区分「没带 chips 字段」（别动缓存）和「带了空数组」（清空缓存）是协议的一部分。
- `ready` 表示手机端是否已配好默认供应商；`provider` / `think` / `build` 只用于手环显示。
- 手环进页面和链路重连（onopen）时都发 `hello`。

### 提问与回答（rid 幂等）

```
→ {"type":"chat_req","session":"s1712…","rid":"s1712…-3-91234","text":"你好"}
← {"type":"chat_ack","rid":"…"}                                  手机收到了，正在请求
← {"type":"chat_res","rid":"…","ok":true,"code":200,"provider":"DeepSeek","text":"正文"}
← {"type":"chat_res","rid":"…","ok":false,"code":401,"msg":"…"}  失败，code 是供应商 HTTP 状态码（0 = 手机端本地失败）
```

- `session`：手环每次进快应用生成一个新号，整个进程内不变；手机端按 session
  存最近 10 轮历史并在请求时拼回去。手环不带历史、不拼 system prompt。
- `rid` 是这一条提问的身份证：弱网重发、断链重连都用同一个 rid。
  手机端据此幂等——已在跑只补 `chat_ack`，已有答案直接重放上次的 `chat_res`
  （账本落盘，进程被杀也在），绝不为同一条 rid 发第二次 HTTP。
- 手环发出去 6 秒没收到 `chat_ack` 就用同一 rid 重发；收到 ack 后等答案，
  超时同样带原 rid 重发。同一 rid 的 `chat_res` 手环只显示一次。
- 手机端答案先进发件箱再发，链路断了等回来补发。
- 旧版手环不带 rid 时，手机端按「session + 内容」合成 rid 并做 4 秒去重（兼容保留）。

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
