// 把 rpk 里的拼音字典转成可 import 的 JS 模块
// 用法: node scripts/build-dict.js
const fs = require('fs')
const path = require('path')

const ROOT = path.resolve(__dirname, '..')
// 原厂 rpk 解包目录（含 assets/dictionary/cn.txt），自己用 unzip 解一份放到 .work/rpk-orig
const SRC = process.env.DICT_SRC || path.join(ROOT, '.work/rpk-orig/components/InputMethod/assets/dictionary')
const OUT = process.env.DICT_OUT || path.join(ROOT, 'watch/src/common/dict.js')

const chars = {}
try {
  Object.assign(chars, JSON.parse(fs.readFileSync(path.join(SRC, 'cn.txt'), 'utf-8')).chars || {})
} catch (e) { console.error('cn.txt 读取失败', e.message) }

const words = {}
for (const letter of 'abcdefghijklmnopqrstuvwxyz'.split('')) {
  const f = path.join(SRC, `words-${letter}.txt`)
  if (!fs.existsSync(f)) continue
  try {
    Object.assign(words, JSON.parse(fs.readFileSync(f, 'utf-8')).words || {})
  } catch (e) { console.error(`words-${letter} 读取失败`, e.message) }
}

const body = `// 由 scripts/build-dict.js 从 BandAI 1.5.17 的输入法字典生成，勿手改
export const CHARS = ${JSON.stringify(chars)}
export const WORDS = ${JSON.stringify(words)}
export default { CHARS, WORDS }
`
fs.mkdirSync(path.dirname(OUT), { recursive: true })
fs.writeFileSync(OUT, body)
console.log('拼音音节', Object.keys(chars).length, '词条', Object.keys(words).length, '→', OUT, (fs.statSync(OUT).size / 1024).toFixed(1) + 'KB')
