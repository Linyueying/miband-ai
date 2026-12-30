// v2 协议纯逻辑（可在 node 里单测，不依赖 Vela 运行时）
//
// 手环只发「这一句」，上下文 / 系统提示词 / 供应商 key / 思考参数全部在手机端。
//   → {"type":"hello","cfg":"1a2b3c4d"}             cfg = 手环本地缓存的配置版本号（没有就不带）
//   ← {"type":"hello_ack","ready":true,"provider":"DeepSeek","think":"high","build":"clean-8",
//      "cfg":"1a2b3c4d","chips":["…"]}               手机端 cfg 与手环不一致（或手环没带）→ 带 chips
//   ← {"type":"hello_ack","ready":true,…,"cfg":"1a2b3c4d","same":true}
//                                                    版本一致 → 不带 chips 字段，短语用本地缓存
//   → {"type":"chat_req","session":"s1712…","rid":"s1712…-3-91234","text":"你好","delivery":1}
//   ← {"type":"chat_ack","rid":"…"}                        手机端收到了，正在请求
//   ← {"type":"chat_res","rid":"…","ok":true,"text":"正文"} | {"ok":false,"code":401,"msg":"…"}
//   → {"type":"ctx_clear","session":"s1712…"}
//   ← {"type":"phone_ping","t":…}  →  {"type":"pong","t":…}
//
// rid 是这一条提问的身份证：弱网重发、断链重连都用同一个 rid，
// 手机端据此重放已完成的答案，手环只显示一次，重复帧也应答。

// cfg 为空（首次运行 / 没有缓存）就不带这个字段：旧手机端只认 type，照样能回
export function hello (cfg) {
  const c = typeof cfg === 'string' ? cfg : ''
  return c ? { type: 'hello', cfg: c } : { type: 'hello' }
}

export function chatReq (session, text, rid) {
  return {
    type: 'chat_req',
    delivery: 1,
    session: String(session || 's0'),
    rid: String(rid || ''),
    text: String(text || '')
  }
}

export function clearCtx (session) {
  return { type: 'ctx_clear', session: String(session || 's0') }
}

export function pong () {
  return { type: 'pong', t: Date.now() }
}

// interconnect 送来的 data 可能是 string / ArrayBuffer / object
export function normalize (d) {
  if (d === null || d === undefined) return null
  if (typeof d === 'string') {
    try { return JSON.parse(d) } catch (e) { return { raw: d } }
  }
  if ((typeof ArrayBuffer !== 'undefined' && d instanceof ArrayBuffer) || (d.byteLength && !d.type)) {
    try {
      const u8 = d.buffer ? new Uint8Array(d.buffer, d.byteOffset, d.byteLength) : new Uint8Array(d)
      let s = ''
      for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i])
      // Vela 部分运行时不提供 escape。ASCII 帧无需转码，其他字节按 UTF-8 解码。
      return JSON.parse(decodeURIComponent(s.replace(/[%\x80-\xff]/g, function (c) {
        return '%' + c.charCodeAt(0).toString(16)
      })))
    } catch (e) { return null }
  }
  return d
}

// 确认帧（chat_ack / pong）：只要 rid
export function readAck (msg) {
  if (!msg || (msg.type !== 'chat_ack' && msg.type !== 'pong')) return null
  return { rid: typeof msg.rid === 'string' ? msg.rid : '' }
}

// 回包归一：ok/text/code/msg/rid，绝不含思考过程（手机端已剥掉）
export function readRes (msg) {
  if (!msg || msg.type !== 'chat_res') return null
  const ok = msg.ok === true
  const text = typeof msg.text === 'string' ? msg.text.trim() : ''
  const rid = typeof msg.rid === 'string' ? msg.rid : ''
  if (ok && !text) return { ok: false, rid, code: msg.code || 0, msg: '回包为空' }
  return { ok: ok && !!text, text, rid, code: msg.code || 0, msg: msg.msg || '' }
}

// 与 Android 下行保持相同的上限。接收端只缓存当前问题，按序追加，不按对方给的 n 预分配。
const MAX_PARTS = 128
const MAX_REPLY = 65536

function validPart (m) {
  return m && m.type === 'res_part' && typeof m.i === 'number' && typeof m.n === 'number' &&
    m.i === Math.floor(m.i) && m.i >= 0 &&
    m.n === Math.floor(m.n) && m.n >= 2 && m.n <= MAX_PARTS && m.i < m.n &&
    typeof m.data === 'string' && m.data.length > 0 && m.data.length <= 1800
}

// 收件确认丢失时，重复帧要补回对应片号。旧版整包未协商 delivery，无需回执。
export function replayAck (msg, seenNext) {
  if (!msg || !seenNext) return 0
  if (msg.type === 'chat_res') return msg.delivery === 1 && seenNext === 1 ? 1 : 0
  return validPart(msg) && msg.n === seenNext ? msg.i + 1 : 0
}

function completeReply (msg, rid, next) {
  if (!msg || msg.rid !== rid || typeof msg.ok !== 'boolean') return null
  // 新协议不能确认只有信封、没有业务内容的坏帧。旧版空正文保留原有错误提示。
  if (next && (msg.ok ? typeof msg.text !== 'string' || !msg.text.trim() : typeof msg.msg !== 'string')) return null
  const result = readRes(msg)
  return result ? { partial: null, next, result } : null
}

// next 为已经收妥的这一片的序号 + 1。跳号、错会话或损坏的尾片不能推进手机发件箱。
export function acceptReply (msg, rid, partial) {
  if (!msg || !rid || msg.rid !== rid) return null
  if (msg.type === 'chat_res') return completeReply(msg, rid, msg.delivery === 1 ? 1 : 0)
  if (!validPart(msg)) return null
  if (partial && (partial.rid !== rid || partial.n !== msg.n)) return null
  const parts = partial ? partial.parts : []
  const next = msg.i + 1
  if (msg.i < parts.length) {
    return parts[msg.i] === msg.data ? { partial, next, result: null } : null
  }
  if (msg.i !== parts.length) return null
  const size = (partial ? partial.size : 0) + msg.data.length
  if (size > MAX_REPLY) return null
  const updated = parts.concat([msg.data])
  if (next < msg.n) {
    return { partial: { rid, n: msg.n, parts: updated, size }, next, result: null }
  }
  try {
    return completeReply(JSON.parse(updated.join('')), rid, next)
  } catch (e) { return null }
}

// hello_ack 归一：ready / provider / chips / cfg
// hasChips 区分「手机端没带 chips 字段」（版本一致，别动本地缓存）和「带了但为空数组」（本地缓存清空）
export function readHello (msg) {
  if (!msg || msg.type !== 'hello_ack') return null
  const hasChips = Array.isArray(msg.chips)
  const chips = hasChips ? msg.chips.filter(function (c) { return typeof c === 'string' && c }) : []
  return {
    ready: msg.ready === true,
    provider: typeof msg.provider === 'string' ? msg.provider : '',
    think: typeof msg.think === 'string' ? msg.think : '',
    hasChips: hasChips,
    chips: chips,
    cfg: typeof msg.cfg === 'string' ? msg.cfg : '',
    build: typeof msg.build === 'string' ? msg.build : ''
  }
}

// ---------------------------------------------------------------------------
// 折行 / 分块（纯逻辑，node 里可直接单测；Vela 运行时不用假装有）
//
// 这段规则原本在 index.ux 的 <script> 里（chWidth / isHalf / NO_HEAD / wrapText / blocksOf）。
// 规则一个字都没改，只是挪到能单测的地方：草稿要显示成几块、每块多高，
// 决定用户正在打的字会不会跑到键盘边界下面，必须能被断言覆盖。
//   212 设计宽、左右各 14 内边距 → 正文 184px；15px 汉字一行最多 12 个，
//   保守按 11 个字折行（宁可提前换行也不能溢出）。
// ---------------------------------------------------------------------------
export const FONT = 15
export const LINE_W = 168   // 保守折行宽度（见上）
export const LINE_H = 20
export const BLOCK_LINES = 12   // 一块最多几行：单节点写太长时 Vela 只画到节点高度附近，超出部分看不到
export const BLOCK_PAD = 4      // 每块多给 4px 余量，折行/行距的小误差只落在一块内

// 全角按 15px、半角按 7.8px 估（保守一点，宁可提前换行也不要一行塞不下）
export function chWidth (c) {
  const code = c.charCodeAt(0)
  if (c === '\n') return 0
  if (c === ' ') return 4
  if (code > 0x2e7f) return FONT
  if (code >= 0x41 && code <= 0x5a) return 9.5
  return 7.8
}

// 不能出现在行首的标点：遇到就把上一行最后一个字挪下来陪它
const NO_HEAD = '，。、；：！？）】》”’%·…—'

function isHalf (c) {
  const code = c.charCodeAt(0)
  return (code >= 0x30 && code <= 0x39) || (code >= 0x41 && code <= 0x5a) || (code >= 0x61 && code <= 0x7a)
}

// 分片按码点切分，排版时同样不能在一个表情的高、低代理之间插入换行。
function isPair (s, i) {
  const high = s.charCodeAt(i)
  if (high < 0xd800 || high > 0xdbff) return false
  const low = s.charCodeAt(i + 1)
  return low >= 0xdc00 && low <= 0xdfff
}

export function wrapText (text, lineW, measure) {
  const widthOf = measure || chWidth
  const limit = lineW === undefined ? LINE_W : lineW
  const src = String(text == null ? '' : text)
  const out = []
  let cur = ''
  let w = 0
  const flush = function () { out.push(cur); cur = ''; w = 0 }
  for (let i = 0; i < src.length; i++) {
    let c = src[i]
    if (isPair(src, i)) c += src[++i]
    if (c === '\n') { flush(); continue }
    const cw = widthOf(c)
    if (w + cw > limit && cur.length > 0) {
      const last = cur.length - (isPair(cur, cur.length - 2) ? 2 : 1)
      if (NO_HEAD.indexOf(c) >= 0 && last > 0) {
        const moved = cur.slice(last)
        cur = cur.slice(0, last)
        flush()
        cur = moved + c
        w = widthOf(moved) + cw
        continue
      }
      if (isHalf(c) && cur.length > 1) {
        const sp = cur.lastIndexOf(' ')
        if (sp > 0 && cur.length - sp < 12) {
          const rest = cur.slice(sp + 1)
          cur = cur.slice(0, sp)
          flush()
          cur = rest + c
          for (let k = 0; k < cur.length; k++) {
            let token = cur[k]
            if (isPair(cur, k)) token += cur[++k]
            w += widthOf(token)
          }
          continue
        }
      }
      flush()
      cur = c
      w = cw
    } else {
      cur += c
      w += cw
    }
  }
  if (cur.length > 0 || out.length === 0) out.push(cur)
  return out
}

// 折行 + 分块：草稿和正式消息共用同一套块结构 {line, h, mt}
//   - 每块最多 maxLines 行（单节点太高 Vela 不画）
//   - 块高 = 行数 × lineH + pad（块内自带的折行余量）
//   - 只有第一块带 margin-top: 6（和原来 blocksOf 完全一致）
// opts = { lineW, lineH, pad, maxLines, measure }，默认按正式消息排版。
export function draftBlocks (text, opts) {
  const o = opts || {}
  const lineW = o.lineW === undefined ? LINE_W : o.lineW
  const lineH = o.lineH === undefined ? LINE_H : o.lineH
  const pad = o.pad === undefined ? BLOCK_PAD : o.pad
  const maxLines = o.maxLines === undefined ? BLOCK_LINES : o.maxLines
  const src = String(text == null ? '' : text)
  if (!src) return []
  const rows = wrapText(src, lineW, o.measure)
  const out = []
  for (let i = 0; i < rows.length; i += maxLines) {
    const part = rows.slice(i, i + maxLines)
    out.push({
      line: part.join('\n'),
      h: part.length * lineH + pad,
      mt: i === 0 ? 6 : 0
    })
  }
  return out
}
