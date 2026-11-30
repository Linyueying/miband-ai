// 下载 vela-watch-5.0 镜像并创建 212x520 的 VVD（手环 10 物理尺寸 1:1）
// 用法: cd watch && npm i && node ../tools/make-vvd.js
const path = require('path')
const { createRequire } = require('module')
const req = createRequire(path.join(process.env.RPK_PROJECT || path.resolve(__dirname, '../watch'), 'package.json'))
const emu = req('@aiot-toolkit/emulator')

const NAME = process.env.VVD || 'Vela_BandAI'
const W = process.env.VVD_W || '212'
const H = process.env.VVD_H || '520'
const IMAGE = process.env.VVD_IMAGE || 'vela-watch-5.0'

const m = new emu.VvdManager({ sdkHome: emu.defaultSDKHome, vvdHome: emu.defaultVvdHome })

async function main() {
  console.log('sdkHome', emu.defaultSDKHome, 'vvdHome', emu.defaultVvdHome)
  const fs = require('fs')
  const imageDir = path.resolve(emu.defaultSDKHome, 'system-images', IMAGE)
  if (!fs.existsSync(path.join(imageDir, 'nuttx'))) {
    console.log('下载镜像', IMAGE)
    const d = await m.downloadImage(IMAGE, { parallelStreams: 6, cliProgress: true })
    await d.downlodPromise
  } else {
    console.log('镜像已存在', imageDir)
  }
  console.log('create vvd', NAME, W + 'x' + H, imageDir)
  m.createVvd({
    name: NAME, width: W, height: H, arch: 'arm',
    imageDir, imageType: IMAGE, customLcdRadius: ''
  })
  console.log('done:', path.resolve(emu.defaultVvdHome, NAME + '.vvd'))
}
main().catch(e => { console.error('FAILED', (e && (e.stack || e.message)) || e); process.exit(1) })
