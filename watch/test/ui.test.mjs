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
