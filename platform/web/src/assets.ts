import { writeFiles, type RuntimeFile, type SolunaModule } from './runtime'

// HTTP/1.1 同源通常只有 6 条并发连接，首屏与运行期各自用同一个上限。
const CONCURRENCY = 6
const RETRIES = 2

export function gameFetcher(base: URL, urls: Record<string, string>) {
  return async (path: string): Promise<RuntimeFile> => {
    const url = new URL(`game/${urls[path] ?? path}`, base)
    let lastError: unknown
    for (let attempt = 0; attempt <= RETRIES; attempt += 1) {
      try {
        const response = await fetch(url, { credentials: 'omit' })
        if (!response.ok) {
          throw new Error(`HTTP ${response.status}`)
        }
        return { path, data: new Uint8Array(await response.arrayBuffer()) }
      }
      catch (error) {
        lastError = error
        if (attempt < RETRIES) {
          await new Promise(resolve => setTimeout(resolve, 200 * (attempt + 1)))
        }
      }
    }
    throw new Error(`${path}: ${lastError instanceof Error ? lastError.message : String(lastError)}`)
  }
}

export async function fetchBoot(
  paths: string[],
  fetchFile: (path: string) => Promise<RuntimeFile>,
  onDone: (done: number, total: number) => void,
): Promise<RuntimeFile[]> {
  const files: RuntimeFile[] = []
  let next = 0
  let done = 0
  const worker = async () => {
    while (next < paths.length) {
      const index = next++
      files[index] = await fetchFile(paths[index])
      onDone(++done, paths.length)
    }
  }
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, paths.length) }, worker))
  return files
}

/** 首关预取与场景需求共用队列。场景需要的文件先占用空出的连接。 */
export class AssetLoader {
  private readonly allowed: Set<string>
  private readonly pending = new Set<string>()
  private readonly urgent = new Set<string>()
  private readonly active = new Set<string>()
  private readonly installed = new Set<string>()
  private module?: SolunaModule

  constructor(
    paths: string[],
    private readonly fetchFile: (path: string) => Promise<RuntimeFile>,
    private readonly onBusy: (busy: boolean) => void,
  ) {
    this.allowed = new Set(paths)
  }

  attach(module: SolunaModule): void {
    this.module = module
    this.pump()
  }

  request(paths: unknown[], urgent = false): void {
    for (const path of paths) {
      if (typeof path !== 'string' || !this.allowed.has(path) || this.active.has(path) || this.installed.has(path)) {
        continue
      }
      if (urgent) {
        this.pending.delete(path)
        this.urgent.add(path)
      }
      else if (!this.urgent.has(path)) {
        this.pending.add(path)
      }
    }
    this.pump()
  }

  private pump(): void {
    const module = this.module
    if (!module) {
      return
    }
    while (this.active.size < CONCURRENCY) {
      const queue = this.urgent.size > 0 ? this.urgent : this.pending
      const next = queue.values().next()
      if (next.done) {
        break
      }
      const path = next.value
      queue.delete(path)
      this.active.add(path)
      void this.fetchFile(path).then((file) => {
        writeFiles(module, [file])
        this.installed.add(path)
      }).catch((error) => {
        // 保留重试机会，玩家再次进入场景时可重请求失败的文件。
        console.warn('[assets] 加载失败', path, error)
      }).finally(() => {
        this.active.delete(path)
        this.pump()
      })
    }
    this.onBusy(this.active.size > 0)
  }
}
