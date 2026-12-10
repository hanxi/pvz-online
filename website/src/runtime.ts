// soluna wasm 运行时加载（形态对齐 cloudwu/deepfuture 的 website/src/runtime.ts）。
// 只做三件事：拿到 createApp 工厂、把游戏文件写进 MEMFS、按 soluna 约定启动。
export interface SolunaModule {
  FS: {
    mkdir: (path: string) => void
    writeFile: (path: string, data: Uint8Array, options?: { canOwn?: boolean }) => void
  }
}

export type SolunaAppFactory = (options: Record<string, unknown>) => Promise<SolunaModule>

export interface RuntimeFile {
  path: string
  data: Uint8Array
}

export interface StartOptions {
  runtimeUrl: string
  baseUrl: URL
  arguments: string[]
  canvas: HTMLCanvasElement
  files: RuntimeFile[]
  onError?: (reason: unknown) => void
}

function ensureDirectory(module: SolunaModule, dir: string): void {
  let current = ''
  for (const part of dir.split('/').filter(Boolean)) {
    current += `/${part}`
    try {
      module.FS.mkdir(current)
    }
    catch {
      // 目录已存在
    }
  }
}

async function loadFactory(runtimeUrl: string): Promise<SolunaAppFactory> {
  const runtime = await import(/* @vite-ignore */ runtimeUrl)
  if (typeof runtime.default !== 'function') {
    throw new TypeError('soluna.js 没有导出 createApp 默认导出')
  }
  return runtime.default as SolunaAppFactory
}

export async function startSoluna(options: StartOptions): Promise<void> {
  const factory = await loadFactory(options.runtimeUrl)
  await factory({
    arguments: options.arguments,
    canvas: options.canvas,
    locateFile: (path: string) => new URL(path, options.baseUrl).href,
    print: (text: string) => console.log('[lua]', text),
    printErr: (text: string) => console.warn('[lua]', text),
    onAbort: (reason: unknown) => options.onError?.(reason),
    onExit: (status: number) => options.onError?.(`soluna exited with ${status}`),
    preRun: [
      (module: SolunaModule) => {
        for (const file of options.files) {
          const slash = file.path.lastIndexOf('/')
          if (slash > 0) {
            ensureDirectory(module, file.path.slice(0, slash))
          }
          module.FS.writeFile(`/${file.path}`, file.data, { canOwn: true })
        }
      },
    ],
  })
}
