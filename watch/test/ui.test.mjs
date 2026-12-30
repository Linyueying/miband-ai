// 在 Node 中跑真实 UX 脚本，替代系统模块和时钟，不模拟 Vela 绘制。
import assert from 'node:assert/strict'
import * as protocol from '../src/common/proto.js'
import { loadUx } from './load-ux.mjs'

const { ux, instance: chat } = loadUx('pages/index/index.ux')
const { instance: button } = loadUx('components/BandButton.ux')

// 走页面实际的输入路径，防止草稿误用正式消息的 12 行分块。
const { instance: editor } = loadUx('pages/index/index.ux')
editor.openKb()
editor.scrollTop = 73
const longText = '一二三四五六七八九十'.repeat(5)
for (const c of longText) {
  editor.onComplete({ detail: { content: c } })
  const rows = protocol.wrapText('用户: ' + editor.input)
  assert.equal(editor.draftList.map(b => b.line).join('\n'), rows.join('\n'))
  assert.ok(editor.draftList.every(b => b.h <= 60), '草稿块不能超过三行视口')
  assert.equal(editor.scrollTop, 73)
}
assert.equal(protocol.wrapText('用户: ' + longText).length, 5)
assert.ok(editor.draftTop > 0)
for (let i = 0; i < 20; i++) editor.onDelete()
assert.equal(editor.draftList.length, 1)
assert.equal(editor.draftList[0].line.replace(/\n/g, ''), '用户: ' + longText.slice(0, 30))
editor.useChip('问'.repeat(469) + '尾')
assert.equal(editor.input.length, 500)
assert.ok(editor.draftList.at(-1).line.endsWith('尾'))
assert.equal(editor.scrollTop, 73)
editor.openKb()
const previousTop = editor.draftTop
editor.openKb()
assert.notEqual(editor.draftTop, previousTop)
assert.equal(editor.blocksOf(longText).length, 1)

const { instance: mixed } = loadUx('pages/index/index.ux')
const wide = '测试' + 'Wm'.repeat(25) + '结束'
mixed.useChip(wide)
const lines = mixed.draftList.flatMap(b => b.line.split('\n'))
assert.equal(mixed.input, wide)
assert.equal(lines.join('').replace(/^用户: */, ''), wide)
assert.ok(lines.every(line => line.length * 15 <= 184))

const frames = []
chat.conn = { send: ({ data }) => frames.push(data) }
chat.session = 'ui'
chat.seen = {}
chat.online = true
chat.ready = true

function tap (kind) {
  const tag = ux.match(new RegExp('<band-button kind="' + kind + '"[^>]*>'))[0]
  const handler = tag.match(/@action="(\w+)"/)[1]
  button.$emit = event => {
    assert.equal(event, 'action')
    chat[handler]()
  }
  button.press()
  assert.ok(button.pressed)
  button.release()
  button.tap()
  assert.equal(button.pressed, false)
}

tap('field')
assert.ok(chat.kb)
chat.onComplete({ detail: { content: '你好啊' } })
chat.onDelete()
tap('field')
assert.equal(chat.kb, false)
tap('tool')
assert.ok(chat.chipsOpen)
tap('close')
assert.equal(chat.chipsOpen, false)
tap('tool')
chat.useChip('，请解释')
assert.equal(chat.input, '你好，请解释')
assert.ok(chat.kb && chat.draftOpen && !chat.chipsOpen)
assert.equal(chat.scrollTop, 0)

tap('send')
assert.ok(!chat.kb && !chat.draftOpen && chat.thinking)
assert.equal(frames.length, 1)
const req = frames[0]
assert.equal(req.type, 'chat_req')
assert.equal(req.text, '你好，请解释')
chat.pend.lastSend -= 7000
chat.tickPending()
assert.equal(frames[1].rid, req.rid)
chat.onMessage({ data: { type: 'chat_ack', rid: req.rid } })
assert.ok(chat.pend.acked)
chat.onLinkDown()
assert.equal(chat.online, false)
chat.pend.lastSend -= 4000
chat.onLinkUp()
assert.equal(frames.at(-1).rid, req.rid)
assert.equal(frames.at(-1).session, 'ui')
const reply = { data: { type: 'chat_res', rid: req.rid, ok: true, text: '长回答'.repeat(500) + '结束' } }
chat.onMessage(reply)
assert.ok(!chat.thinking && !chat.hasPend())
const count = chat.list.length
assert.ok(count > 2 && chat.list.at(-1).line.endsWith('结束'))
chat.onMessage(reply)
assert.equal(chat.list.length, count)
tap('clear')
assert.equal(chat.list.length, 0)
assert.equal(chat.session, 'ui')
assert.ok(!frames.some(frame => frame.type === 'ctx_clear'))
console.log('OK: 按钮、草稿、快捷短语、发送、重试、重连、去重、长回答、清屏')

// 用可控时间和真实页面脚本重放故障。请求/探测回调可以任意延迟、丢失或重复。
function linkFixture ({ autoProbe = true, cache } = {}) {
  let now = 1_000_000
  let seq = 0
  const timers = new Map()
  function schedule (fn, ms, repeat = false) {
    timers.set(seq, { at: now + ms, fn, repeat: repeat && ms })
    return seq++
  }
  function advance (ms) {
    const until = now + ms
    while (timers.size) {
      const [id, job] = [...timers.entries()].sort((a, b) => a[1].at - b[1].at)[0]
      if (job.at > until) break
      now = job.at
      if (job.repeat) job.at += job.repeat
      else timers.delete(id)
      job.fn()
    }
    now = until
  }
  const writes = []
  const probes = []
  const reads = []
  const saves = []
  const conn = {
    getReadyState (cb) {
      probes.push(cb)
      if (autoProbe) cb.success({ status: 1 })
    },
    send (cb) { writes.push(cb) }
  }
  const { instance: page } = loadUx('pages/index/index.ux', {
    interconnect: { instance: () => conn },
    storage: {
      get (cb) {
        reads.push(cb)
        if (cache) cb.success(JSON.stringify(cache))
      },
      set (cb) { saves.push(cb) }
    },
    Date: { now: () => now },
    setTimeout: schedule,
    setInterval: (fn, ms) => schedule(fn, ms, true),
    clearTimeout: id => timers.delete(id),
    clearInterval: id => timers.delete(id)
  })
  page.onInit()
  const receive = data => conn.onmessage({ data })
  const ask = () => {
    page.input = '问题'
    page.send()
    return page.pend.rid
  }
  const sent = type => writes.filter(w => w.data.type === type)
  const close = () => {
    page.onDestroy()
    assert.equal(timers.size, 0)
  }
  return { conn, page, probes, advance, ask, receive, sent, close, reads, saves }
}

const greeting = { type: 'hello_ack', ready: true }
{
  const f = linkFixture({ autoProbe: false })
  const rid = f.ask()
  f.probes[0].fail()
  assert.equal(f.sent('hello').length, 1)
  f.receive(greeting)
  f.probes[0].fail()
  assert.equal(f.sent('chat_req').length, 1)
  assert.equal(f.sent('chat_req')[0].data.rid, rid)
  assert.equal(f.page.online, true)
  f.close()
}

const response = rid => ({ type: 'chat_res', delivery: 1, rid, ok: true, text: '已收到' })
function packets (rid, text) {
  const raw = JSON.stringify({ ...response(rid), text })
  const chunks = raw.match(/[\s\S]{1,1000}/g)
  return chunks.map((data, i) => ({ type: 'res_part', rid, i, n: chunks.length, data }))
}

{
  const f = linkFixture({ autoProbe: false })
  const rid = f.ask()
  f.advance(5000)
  assert.equal(f.probes.length, 2, '探测永不回调不能卡死')
  assert.equal(f.sent('chat_req').length, 0, '离线不盲发')
  f.probes[1].success({ status: 1 })
  f.receive(greeting)
  f.probes[0].fail()
  f.probes[1].fail()
  f.conn.onopen()
  assert.ok(f.page.online && f.page.ready)
  assert.equal(f.sent('chat_req').length, 1)
  assert.equal(f.sent('chat_req')[0].data.delivery, 1)
  f.advance(7000)
  assert.equal(f.sent('chat_req').length, 2)
  f.sent('chat_req')[0].fail()
  f.receive({ type: 'chat_ack', rid })
  f.sent('chat_req')[1].fail()
  f.advance(4000)
  f.receive(greeting)
  assert.ok(f.page.online && f.page.pend.acked)
  assert.equal(f.sent('chat_req').length, 2, '普通握手回包不触发重投')
  for (let i = 0; i < 50; i++) { f.conn.onclose(); f.conn.onopen() }
  assert.equal(f.sent('chat_req').length, 3)
  assert.ok(f.sent('chat_req').every(w => w.data.rid === rid))
  assert.ok(f.sent('hello').length <= 3, '短时间开关连接需限制握手频率')
  f.receive(response(rid))
  const replyCount = f.page.list.length
  assert.equal(f.sent('res_ack').at(-1).data.next, 1)
  f.sent('res_ack').at(-1).fail()
  assert.equal(f.page.status, '完成')
  f.receive(response(rid))
  assert.equal(f.sent('res_ack').length, 2)
  assert.equal(f.page.list.length, replyCount)
  const oldMessage = f.conn.onmessage
  f.close()
  f.probes.at(-1).success({ status: 1 })
  oldMessage({ data: response(rid) })
  f.advance(5000)
  assert.equal(f.sent('res_ack').length, 2, '销毁后不再回包')
}

{
  const f = linkFixture()
  f.receive(greeting)
  const rid = f.ask()
  const parts = packets(rid, '中文😀'.repeat(650) + '结束')
  f.receive(parts[1])
  f.receive({ ...parts[0], rid: rid + '-错' })
  f.receive({ ...response(rid), rid: '' })
  assert.equal(f.sent('res_ack').length, 0)
  f.advance(170000)
  f.receive(parts[0])
  const extended = f.page.pend.expires
  f.advance(10000)
  assert.ok(f.page.hasPend(), '新片应延长等待时间')
  f.receive(parts[0])
  assert.equal(f.page.pend.expires, extended, '重传包不能无限续期')
  f.conn.onclose()
  f.conn.onopen()
  assert.equal(f.page.partial.parts.length, 1)
  assert.equal(f.page.status, '接收中 1/3')
  f.receive(parts[1])
  f.receive(parts[0])
  const tail = parts.at(-1)
  f.receive({ ...tail, data: '?' })
  assert.ok(f.page.hasPend(), '损坏尾片不能确认')
  f.receive(tail)
  f.receive(tail)
  f.receive(parts[0])
  assert.deepEqual(f.sent('res_ack').map(w => w.data.next), [1, 1, 2, 1, 3, 3, 1])
  assert.ok(!f.page.hasPend() && !f.page.partial && !f.page.thinking)
  assert.equal(f.page.list.filter(b => b.line.startsWith('AI: ')).length, 1)
  assert.ok(f.page.list.at(-1).line.endsWith('结束'))
  f.close()
}

{
  const f = linkFixture()
  f.receive(greeting)
  const old = f.ask()
  f.advance(180000)
  assert.ok(!f.page.hasPend() && !f.page.thinking)
  assert.ok(f.sent('chat_req').length <= 24)
  const rid = f.ask()
  f.receive(response(old))
  assert.equal(f.page.pend.rid, rid, '过期回包不影响新问题')
  assert.equal(f.page.list.length, 2)
  const parts = packets(rid, '慢'.repeat(20000))
  for (let i = 0; i < 17; i++) {
    f.advance(20000)
    f.receive(parts[i])
  }
  f.advance(20000)
  assert.ok(!f.page.hasPend() && !f.page.partial, '持续收片也要有硬截止时间')
  f.close()
}

{
  const f = linkFixture({ cache: { cfg: '缺短语' } })
  assert.ok(!f.sent('hello')[0].data.cfg)
  f.receive({ ...greeting, cfg: '新', chips: ['短语'] })
  assert.equal(f.saves.length, 1)
  f.reads[0].success(JSON.stringify({ cfg: '旧', chips: [] }))
  assert.equal(f.page.chipsCfg, '新')
  assert.equal(f.page.chips[0], '短语')
  const g = linkFixture({ cache: JSON.parse(f.saves[0].value) })
  assert.equal(g.sent('hello')[0].data.cfg, '新')
  assert.equal(g.page.chips[0], '短语')
  g.close()
  // 混合同一会话中的重投和回执丢失，跨过滚动去重窗口。
  let first
  for (let i = 0; i < 100; i++) {
    const frame = response(f.ask())
    if (!i) first = frame
    f.receive(frame)
    f.receive(frame)
  }
  f.receive(first)
  assert.equal(f.page.list.length, 200)
  assert.equal(f.sent('res_ack').length, 200)
  assert.equal(Object.keys(f.page.seen).length, 40)
  f.close()
}
{
  const f = linkFixture()
  f.receive(greeting)
  const parts = packets(f.ask(), '行\n'.repeat(4000) + '末尾')
  for (const part of parts) f.receive(part)
  assert.ok(f.page.list.at(-1).line.endsWith('末尾'))
  assert.ok(!f.page.list[0].line.startsWith('AI: '))
  assert.equal(f.page.status, '仅显示回答末尾')
  f.receive(greeting)
  assert.equal(f.page.status, '仅显示回答末尾', '迟到的握手回包不能覆盖裁剪提示')
  assert.equal(f.sent('res_ack').at(-1).data.next, parts.length)
  f.receive(response(f.ask()))
  assert.equal(f.page.status, '完成', '仅移除旧对话时不应提示本条被裁剪')
  f.page.clearAll()
  f.advance(200)
  assert.equal(f.page.scrollTop, 0)
  f.close()
}
console.log('OK: 探测超时、回调乱序、抖动重连、丢回执、分片重传、超时隔离、缓存与生命周期')
