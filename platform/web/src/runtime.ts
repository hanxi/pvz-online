// soluna wasm 运行时加载（形态对齐 cloudwu/deepfuture 的 website/src/runtime.ts）。
// 只做三件事：拿到 createApp 工厂、把游戏文件写进 MEMFS、按 soluna 约定启动。
//
// Web「边玩边下」：启动前只写 boot 清单；其余文件由 assets.ts 在后台
// fetch 完成后调用 writeFiles 追加进同一个 MEMFS（主线程写，Lua worker 通过
// pthread 的 FS 代理可见，见 docs/asset-streaming.md 的 spike 记录）。
export interface SolunaModule {
  FS: {
    mkdir: (path: string) => void
    writeFile: (path: string, data: Uint8Array | string, options?: { canOwn?: boolean }) => void
    /** 存档镜像用（platform/web/src/save.ts）：读回 Lua 刚写的 save.json */
    readFile: (path: string, options?: { encoding?: 'utf8' }) => string | Uint8Array
    /** 只查存在性，不读文件；save.json 可能还没被写过 */
    analyzePath: (path: string) => { exists: boolean }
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
  /**
   * Lua 侧 os.getenv 看到的变量（Module.ENV）。
   * emcc 没加 `-s ENV=...` 时默认是空表，不传的话 `PVZ_STREAM=0`、`PVZ_ATLAS_TRACE=1`
   * 这些调试/回退开关在浏览器里一律读到 nil（见 docs/asset-streaming.md）。
   */
  env?: Record<string, string>
  onError?: (reason: unknown) => void
  /**
   * Lua 侧 print / printErr 的原文。不传就打到 console；传了由调用方决定怎么展示
   * （启动期错误靠 [BOOT] 前缀识别，见 platform/web/src/main.ts）。
   */
  onLog?: (text: string) => void
  /** 运行时实例化完成（preRun 里）回调，供后台预取继续写 MEMFS */
  onModule?: (module: SolunaModule) => void
}

export function ensureDirectory(module: SolunaModule, dir: string): void {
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

/** 把文件写进 MEMFS（目录按需创建）；boot 与后台预取共用 */
export function writeFiles(module: SolunaModule, files: RuntimeFile[]): void {
  for (const file of files) {
    const slash = file.path.lastIndexOf('/')
    if (slash > 0) {
      ensureDirectory(module, file.path.slice(0, slash))
    }
    module.FS.writeFile(`/${file.path}`, file.data, { canOwn: true })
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
    ENV: options.env ?? {},
    locateFile: (path: string) => new URL(path, options.baseUrl).href,
    print: (text: string) => options.onLog ? options.onLog(text) : console.log('[lua]', text),
    printErr: (text: string) => options.onLog ? options.onLog(text) : console.warn('[lua]', text),
    onAbort: (reason: unknown) => options.onError?.(reason),
    onExit: (status: number) => options.onError?.(`soluna exited with ${status}`),
    preRun: [
      (module: SolunaModule) => {
        writeFiles(module, options.files)
        options.onModule?.(module)
      },
    ],
  })
}
