// proto.js 纯逻辑单测：node --input-type=module 跑
// 覆盖：chat_req 带 rid、chat_ack 解析、chat_res 解析（含 ok=false / 空正文）、hello_ack
import assert from 'node:assert'
// 相对路径：测的是本工作区改的这份 proto.js，不是生产目录里的旧文件
import { hello, chatReq, clearCtx, pong, normalize, readRes, readHello, readAck, acceptReply, replayAck,
  draftBlocks, wrapText, LINE_W, LINE_H, BLOCK_PAD, BLOCK_LINES } from '../src/common/proto.js'

// 数一下断言条数，末尾打印（改测试不用再手改这个数字）
let CHECKS = 0
for (const k of ['equal', 'deepEqual', 'ok', 'strictEqual', 'notEqual']) {
  const fn = assert[k]
  if (typeof fn !== 'function') continue
  assert[k] = function () { CHECKS++; return fn.apply(assert, arguments) }
}

// 1. chat_req 必须带同一个 rid 的字符串形式
const req = chatReq('s1712', '你好', 's1712-1-12345')
assert.equal(req.type, 'chat_req')
assert.equal(req.session, 's1712')
assert.equal(req.text, '你好')
assert.equal(req.rid, 's1712-1-12345')
assert.equal(req.delivery, 1)

// 缺参数也不能出 undefined
const req2 = chatReq(null, null, null)
assert.deepEqual(req2, { type: 'chat_req', session: 's0', rid: '', text: '', delivery: 1 })

// 2. hello / clearCtx / pong
assert.deepEqual(hello(), { type: 'hello' })
assert.deepEqual(clearCtx('s1'), { type: 'ctx_clear', session: 's1' })
assert.equal(pong().type, 'pong')

// 3. 回包：正常
const ok = readRes({ type: 'chat_res', ok: true, text: '正文', rid: 'r1', code: 200 })
assert.deepEqual(ok, { ok: true, text: '正文', rid: 'r1', code: 200, msg: '' })

// 4. 回包：ok 但没有正文 → 按失败处理
const empty = readRes({ type: 'chat_res', ok: true, text: '   ', rid: 'r1' })
assert.equal(empty.ok, false)
assert.equal(empty.msg, '回包为空')

// 5. 回包：失败带错误码
const bad = readRes({ type: 'chat_res', ok: false, code: 401, msg: 'invalid key', rid: 'r2' })
assert.deepEqual(bad, { ok: false, text: '', rid: 'r2', code: 401, msg: 'invalid key' })

// 6. 不是 chat_res 就返回 null（pong / ack 不能当答案）
assert.equal(readRes({ type: 'chat_ack', rid: 'r1' }), null)
assert.equal(readRes({ type: 'pong' }), null)

// 7. ack 解析：chat_ack 与 pong 都认，其他返回 null
assert.deepEqual(readAck({ type: 'chat_ack', rid: 'r1' }), { rid: 'r1' })
assert.deepEqual(readAck({ type: 'pong' }), { rid: '' })
assert.equal(readAck({ type: 'chat_res', rid: 'r1' }), null)

// 8. hello_ack
const hi = readHello({ type: 'hello_ack', ready: true, provider: 'DeepSeek', chips: ['a', 1, ''], build: 'clean-7' })
assert.equal(hi.ready, true)
assert.equal(hi.provider, 'DeepSeek')
assert.deepEqual(hi.chips, ['a'])
assert.equal(hi.build, 'clean-7')

// 9. normalize：字符串 / 对象 / 坏 JSON
assert.deepEqual(normalize('{"type":"hello"}'), { type: 'hello' })
assert.deepEqual(normalize({ type: 'x' }), { type: 'x' })
assert.deepEqual(normalize('not json'), { raw: 'not json' })
assert.equal(normalize(null), null)

// 10. 手机端探活帧的形状（XmsLink.probe 里手拼的 JSON 必须能被 normalize 认出来）
const ping = normalize('{"type":"phone_ping","t":1712345678901}')
assert.equal(ping.type, 'phone_ping')

// 11. hello 带上手里的配置版本号；没有版本号就不带这个字段（旧手机端只认 type）
assert.deepEqual(hello('abc12345'), { type: 'hello', cfg: 'abc12345' })
assert.deepEqual(hello(''), { type: 'hello' })
assert.deepEqual(hello(), { type: 'hello' })

// 12. hello_ack 带 chips：hasChips=true，chips 照旧过滤非字符串/空串，cfg 透传
const withChips = readHello({ type: 'hello_ack', ready: true, provider: 'P', chips: ['a', 1, '', 'b'], cfg: '1a2b3c4d' })
assert.equal(withChips.hasChips, true)
assert.deepEqual(withChips.chips, ['a', 'b'])
assert.equal(withChips.cfg, '1a2b3c4d')

// 13. 版本一致（手机端不带 chips 字段）：hasChips=false，chips 是空数组，但和「空数组」不是一回事
const noChips = readHello({ type: 'hello_ack', ready: true, cfg: '1a2b3c4d', same: true })
assert.equal(noChips.hasChips, false)
assert.deepEqual(noChips.chips, [])
assert.equal(noChips.cfg, '1a2b3c4d')

// 14. chips 是空数组：hasChips=true —— 「没有这个键」和「键在但是空」必须分得开
const emptyChips = readHello({ type: 'hello_ack', ready: false, chips: [], cfg: 'ffffffff' })
assert.equal(emptyChips.hasChips, true)
assert.deepEqual(emptyChips.chips, [])
assert.equal(emptyChips.ready, false)

// 15. 缺 cfg 字段 / 缺 chips 字段都不能崩
const noCfg = readHello({ type: 'hello_ack' })
assert.equal(noCfg.cfg, '')
assert.equal(noCfg.hasChips, false)

// 16. 草稿分块（draftBlocks）：草稿区要显示成几块、每块多高 —— 「打字时整屏上滚」那件事的纯逻辑部分
//     页面在用的就是这一套参数（LINE_W / LINE_H / BLOCK_PAD / BLOCK_LINES 从 proto.js 取，和 index.ux 传的一样）
const DRAFT = { lineW: LINE_W, lineH: LINE_H, pad: BLOCK_PAD, maxLines: BLOCK_LINES }
// 草稿区视口 = 3 行（.draftbox 的 max-height: 64px = 3×20 + 4）
const BOX_LINES = 3
const BOX_H = BOX_LINES * LINE_H + BLOCK_PAD

// 空串 → 0 块：草稿区一个节点都不渲染（input 为空时 draftOpen 也是 false）
assert.equal(draftBlocks('', DRAFT).length, 0)
assert.equal(draftBlocks(null, DRAFT).length, 0)

// 3 个字符 → 1 块，高度 = 1×lineH + pad，只有这一块带上边距 6
const b3 = draftBlocks('你好呀', DRAFT)
assert.equal(b3.length, 1)
assert.equal(b3[0].h, LINE_H + BLOCK_PAD)
assert.equal(b3[0].mt, 6)
assert.equal(b3[0].line, '你好呀')

// 40 个字符（15px 汉字按 11 个字折行 = 4 行）：按草稿区 3 行的窗口切 → 多块
const t40 = '一'.repeat(40)
const rows40 = wrapText(t40, LINE_W)
assert.equal(rows40.length, 4)
const b40 = draftBlocks(t40, { lineW: LINE_W, lineH: LINE_H, pad: BLOCK_PAD, maxLines: BOX_LINES })
assert.ok(b40.length > 1)
// 草稿区不撑破：每一块都不高于 3 行窗口（+pad），单节点永远不会比草稿区高 —— 高了 Vela 就不画/画不全
for (let i = 0; i < b40.length; i++) assert.ok(b40[i].h <= BOX_H)
// 每块高度 = 自己那几行 × lineH + pad，且只有第一块带 6px 上边距
assert.equal(b40[0].h, BOX_H)
assert.equal(b40[0].mt, 6)
assert.equal(b40[b40.length - 1].mt, 0)
// 一个字都不能丢：块拼回去 == 原折行结果（草稿区只靠内部滚动看尾巴，不靠截断）
assert.equal(b40.map(function (b) { return b.line }).join('\n'), rows40.join('\n'))

// 3 行以内的草稿正好铺满草稿区（64px），不用内部滚动
const b30 = draftBlocks('一'.repeat(30), { lineW: LINE_W, lineH: LINE_H, pad: BLOCK_PAD, maxLines: BOX_LINES })
assert.equal(wrapText('一'.repeat(30), LINE_W).length, 3)
assert.equal(b30.length, 1)
assert.equal(b30[0].h, BOX_H)

// 正式消息走的是同一套（maxLines = BLOCK_LINES = 12）：40 个字符只有一块，高度是行数×lineH+pad
const m40 = draftBlocks(t40, DRAFT)
assert.equal(m40.length, 1)
assert.equal(m40[0].h, 4 * LINE_H + BLOCK_PAD)
// 很长的一条（600 个半角字符）→ 多块，且没有一块超过 12 行
const mLong = draftBlocks('x'.repeat(600), DRAFT)
assert.ok(mLong.length > 1)
for (let i = 0; i < mLong.length; i++) assert.ok(mLong[i].h <= BLOCK_LINES * LINE_H + BLOCK_PAD)
assert.equal(mLong[0].mt, 6)
assert.equal(mLong[1].mt, 0)

// 17. 真正的 UTF-8 数据、非零偏移、百分号、无效字节。
const answer = { type: 'chat_res', rid: 'r', ok: true, text: '100% 🎵\n你好\\"' }
const raw = JSON.stringify(answer)
const bytes = new TextEncoder().encode(raw)
assert.deepEqual(normalize(bytes.buffer), answer)
const view = Buffer.concat([Buffer.of(0), bytes, Buffer.of(0)])
assert.deepEqual(normalize(new DataView(view.buffer, view.byteOffset + 1, bytes.length)), answer)
assert.equal(normalize(new Uint8Array([34, 0xff, 34])), null)

// 18. 单帧、分片、旧包和状态污染。第一片被接受后，非法尾片不会破坏已经收到的前缀。
assert.equal(acceptReply(answer, 'r', null).next, 0)
assert.equal(acceptReply({ ...answer, delivery: 1 }, 'r', null).next, 1)
assert.equal(acceptReply(answer, 'other', null), null)
assert.equal(acceptReply({ ...answer, ok: 'true' }, 'r', null), null)
assert.equal(acceptReply({ ...answer, delivery: 1, text: '' }, 'r', null), null)
assert.equal(acceptReply({ ...answer, delivery: 1, ok: false }, 'r', null), null)
assert.equal(acceptReply({ ...answer, delivery: 1, ok: false, msg: '超时' }, 'r', null).next, 1)
const first = { type: 'res_part', rid: 'r', i: 0, n: 2, data: raw.slice(0, 9) }
const last = { ...first, i: 1, data: raw.slice(9) }
for (const extra of [{ n: 129 }, { n: -1 }, { i: -1 }, { i: 0.1 }, { n: '2' }, { i: 1 },
  { data: null }, { data: 'x'.repeat(1801) }, { data: '' }, { rid: 'other' }]) {
  assert.strictEqual(acceptReply({ ...first, ...extra }, 'r', null), null)
}
const received = acceptReply(first, 'r', null)
assert.equal(received.next, 1)
assert.equal(received.result, null)
const partial = received.partial
assert.strictEqual(acceptReply(first, 'r', partial).partial, partial)
assert.equal(acceptReply({ ...first, data: 'different' }, 'r', partial), null)
assert.equal(acceptReply({ ...last, n: 3 }, 'r', partial), null)
assert.equal(acceptReply({ ...last, data: '{' }, 'r', partial), null)
assert.equal(acceptReply({ ...last, data: last.data.replace('"rid":"r"', '"rid":"x"') }, 'r', partial), null)
assert.equal(acceptReply(last, 'r', { ...partial, size: 65536 }), null)
const completed = acceptReply(last, 'r', partial)
assert.equal(completed.next, 2)
assert.equal(completed.partial, null)
assert.deepEqual(completed.result, readRes(answer))
assert.equal(replayAck(first, 2), 1)
assert.equal(replayAck(last, 2), 2)
assert.equal(replayAck(last, 3), 0)
assert.equal(replayAck(answer, 1), 0)
assert.equal(replayAck({ ...answer, delivery: 1 }, 1), 1)
assert.deepEqual(wrapText('中🎵文', 30), ['中🎵', '文'])
assert.deepEqual(wrapText('中🎵！', 30), ['中', '🎵！'])

console.log('proto.js 全部 ' + CHECKS + ' 组断言通过')
