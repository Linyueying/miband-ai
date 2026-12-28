// 在 Node 中跑真实 UX 脚本，替代系统模块和时钟，不模拟 Vela 绘制。
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import * as protocol from '../src/common/proto.js'

function loadUx (path) {
  const ux = readFileSync(new URL('../src/' + path, import.meta.url), 'utf8')
  const script = ux.match(/<script>([\s\S]*?)<\/script>/)[1]
    .replace(/^import .*$/gm, '').replace('export default', 'page =')
  const env = {
    ...protocol,
    setInterval: () => 1, clearInterval: () => {},
    setTimeout: () => 1, clearTimeout: () => {}
  }
  runInNewContext(script, env)
  const page = env.page
  return { ux, instance: Object.assign(page, page.private || page.data) }
}

const { ux, instance: chat } = loadUx('pages/index/index.ux')
const { instance: button } = loadUx('components/BandButton.ux')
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
