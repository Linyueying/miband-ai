// DeliveryTest 通过 stdin / stdout 代替蓝牙，运行实际的手环页面脚本。
import { createInterface } from 'node:readline'
import assert from 'node:assert/strict'
import { loadUx } from './load-ux.mjs'

let now
const { instance: page } = loadUx('pages/index/index.ux', { Date: { now: () => now } })
let sent, displayed
page.session = 's1'
page.online = true
page.seen = {}
page.conn = { send ({ data }) { sent = data } }
const push = page.pushMsg.bind(page)
page.pushMsg = (role, text) => {
  if (role === 'ai') {
    assert.equal(displayed, undefined)
    displayed = text
  }
  return push(role, text)
}

for await (const line of createInterface({ input: process.stdin })) {
  sent = displayed = undefined
  const split = line.indexOf('\t')
  now = Number(line.slice(0, split))
  const frame = line.slice(split + 1)
  if (frame === 'start') {
    assert.ok(!page.hasPend())
    page.clearAll()
    page.input = '问题'
    page.send()
    assert.equal(sent.type, 'chat_req')
    console.log(JSON.stringify(sent))
  } else {
    page.onMessage({ data: Buffer.from(frame, 'utf8') })
    assert.equal(sent.type, 'res_ack')
    console.log(JSON.stringify({ receipt: sent, displayed }))
  }
}
page.onDestroy()
