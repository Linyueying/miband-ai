import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'
import * as protocol from '../src/common/proto.js'

export function loadUx (path, system = {}) {
  const ux = readFileSync(new URL('../src/' + path, import.meta.url), 'utf8')
  const script = ux.match(/<script>([\s\S]*?)<\/script>/)[1]
    .replace(/^import .*$/gm, '').replace('export default', 'page =')
  const env = {
    ...protocol,
    setInterval: () => 1, clearInterval: () => {},
    setTimeout: () => 1, clearTimeout: () => {},
    ...system
  }
  runInNewContext(script, env)
  const page = env.page
  return { ux, instance: Object.assign(page, page.private || page.data) }
}
