import { startSoluna, type RuntimeFile } from './runtime'
import './style.css'

const canvas = document.querySelector<HTMLCanvasElement>('#canvas')
const status = document.querySelector<HTMLDivElement>('#status')
if (!canvas || !status) {
  throw new Error('缺少 #canvas / #status')
}

const base = new URL(import.meta.env.BASE_URL, window.location.href)

function setStatus(text: string): void {
  status!.textContent = text
}

function fail(error: unknown): void {
  setStatus(`启动失败：${error instanceof Error ? error.message : String(error)}`)
  console.error(error)
}

async function fetchFiles(): Promise<RuntimeFile[]> {
  const response = await fetch(new URL('game/manifest.json', base))
  if (!response.ok) {
    throw new Error(`game/manifest.json: HTTP ${response.status}（先跑 pnpm run prepare:runtime）`)
  }
  const manifest = (await response.json()) as string[]
  const files: RuntimeFile[] = []
  for (let i = 0; i < manifest.length; i += 1) {
    const path = manifest[i]
    setStatus(`加载资源 ${i + 1}/${manifest.length}：${path}`)
    const file = await fetch(new URL(`game/${path}`, base))
    if (!file.ok) {
      throw new Error(`${path}: HTTP ${file.status}`)
    }
    files.push({ path, data: new Uint8Array(await file.arrayBuffer()) })
  }
  return files
}

async function main(): Promise<void> {
  setStatus('加载运行时…')
  const files = await fetchFiles()
  setStatus('启动 soluna…')
  await startSoluna({
    runtimeUrl: new URL('runtime/soluna.js', base).href,
    baseUrl: new URL('runtime/', base),
    // pvzmat.wasm 是 extlua side module（材质 + 网络桥），main.game 的
    // extlua_preload 按 cpath 找它；文件由 prepare-runtime 打进清单的 bin/wasm/ 下。
    arguments: ['main.game', 'cpath=/bin/wasm/?.wasm'],
    canvas: canvas!,
    files,
    onError: fail,
  })
  setStatus('')
}

void main().catch(fail)
