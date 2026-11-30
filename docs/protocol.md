# BandAI 双端协议备忘（重建手表端时按这个写）

手机端 = 官方 APK 注入版（`com.sarmon.interconnfetch.*`），只做哑代理：凡手表发来的
`fetch_request` 就直连发 HTTP，把结果原样回给手表。手表端 = 自写 rpk，负责 UI 与拼上下文。

## 通道

`system.interconnect`（manifest features 必须声明），包名必须与手机 APK 一致。

```js
import interconnect from '@system.interconnect'
const c = interconnect.instance()
c.getReadyState({ success: d => d.status === 1, fail: () => {} })  // 1 连接 / 2 断开
c.onmessage = d => JSON.parse(d.data)                              // d.data 通常是字符串
c.onopen / c.onclose / c.onerror                                   // onerror.code: 1001 手机 App 未装, 1006 断开
c.send({ data: {...} })
```

## 消息

```
→ {type:"fetch_request", url, method, headers, data, responseType, connectTimeout, readTimeout}
← {type:"fetch_response", code, message, data, headers}
```

- `code === 0` 是**传输失败**分支；成功时才是真实 HTTP 状态码。判失败写 `code !== 200 && code !== 0`。
- `responseType === "json"` 时手机端已 `JSON.parse` 过，手表端拿到的是对象，别二次 parse。
- `responseType === "file"` 时手机端把响应写进 cacheDir，回传绝对路径。

## 控制类消息（自建部分，非原版协议）

```
手表 → 手机  {type:"config_req"}                     手环进页面就发，手机端回推配置
手机 → 手表  {type:"config_push", providers:[...], default, chips, systemPrompt}
手表 → 手机  {type:"ctx_clear", session:"..."}        只在用户点「清空对话」时发
```

- `config_req` 写在 `bind()` 里，`onopen` 里再发一次兜底（`onopen` 在已连接时不会触发）。
- 配置落 `system.storage`，rpk 里**不要硬编码任何远程配置地址**。
- `ctx_clear` 别用于握手，否则每次进页面就抹历史。

## UI 硬规则（手表 10，212×520，designWidth 212）

- 动画只用 JS 逐帧（`setInterval` 50–60ms + 数组整体替换 + inline style 插值）；`@keyframes` 真机不执行。
- `scroll` 内的 text 可能不渲染；小屏优先纵向流 + `width:100%` + `lines` 截断。
- 回调 / `setInterval` / `send` 回调里的 `this` 不是组件实例，先 `const self = this`。
- 数组 `push` 不触发渲染，要 `this.list = this.list.slice().concat(x)`。
- 选择器只支持 class / id / 标签，不支持后代、伪类。
- 状态行常显（`已连接/已发送/思考中/失败(code)`），这是唯一调试面；构建标记 `· bNN` 放标题副标题。
