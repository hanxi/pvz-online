// 站点入口：先等「首屏必需集」，再启动 soluna，剩下的图集/骨架在后台并行预取。
//
// 首屏体验：soluna 起不来之前页面是空白的，所以加载阶段用 index.html 里的
// #loading 卡片顶住——游戏背景 + 胶囊进度条 + 贴士轮播，出第一帧后再淡出。
// 音频（BGM 11.9MB）不在 boot 里，作为后台层排在最后，进场景时由 Lua 侧的
// audio.tick 重试接上（见 src/audio/audio.lua）。
//
// 没跑过 prepare-runtime 时 manifest 不存在；跑过但没生成分层清单（老构建）
// 时 manifest 只有 boot（tiers 为空），行为与改动前一致（全部同步加载）。
//
// `?pvz_stream=0` 之类的 query 会转成 Lua 侧 os.getenv 可见的 PVZ_* 变量（Module.ENV），
// 这是浏览器里关闭边玩边下 / 开调试开关的入口。
import { startSoluna, writeFiles, type RuntimeFile, type SolunaModule } from './runtime'
import { flushSave, restoreSave, SAVE_ENV, SAVE_MARKER } from './save'
import { installMobileShell } from './mobile'
import './style.css'

// Web 端超采样（等效 SSAA）：文字与精灵靠它去台阶；圆角另有片元 SDF（解析覆盖），
// 不依赖这层。做法：把 devicePixelRatio 抬到 ≥2，引擎侧 `main.game` 已写
// `high_dpi : true`，sokol 会把 framebuffer 扩到 CSS 尺寸的 N 倍，再由浏览器缩回 ——
// 文字/精灵边缘都吃这一层。上限 3：DPR=3 的手机按原生分辨率画，不再往上抬。
// `?pvz_ss=1` 强制 1×（排查低端机/做对照），`?pvz_ss=2..4` 强制指定倍数；
// `=0` 不覆盖 dpr（屏幕本身 dpr≥2 时与默认无差别）。
// 注意：覆盖条件必须写 `!==` 而不是 `> 1`，否则 dpr=2 的屏上 `=1` 会被当成「不覆盖」，
// 根本回不到 1×，A/B 对照就失真了。
const native_dpr = window.devicePixelRatio || 1
const supersample = ((): number => {
  const raw = new URLSearchParams(location.search).get('pvz_ss')
  if (raw === '0') return native_dpr
  const fallback = Math.min(Math.max(native_dpr, 2), 3)
  if (!raw) return fallback
  const n = Number(raw)
  return Number.isFinite(n) && n > 0 ? Math.min(n, 4) : fallback
})()
if (supersample !== native_dpr) {
  Object.defineProperty(window, 'devicePixelRatio', {
    configurable: true,
    get: () => supersample,
  })
}

const canvas = document.querySelector<HTMLCanvasElement>('#canvas')
const status = document.querySelector<HTMLDivElement>('#status')
const hint = document.querySelector<HTMLDivElement>('#hint')
const loading = document.querySelector<HTMLDivElement>('#loading')
const loadingBg = document.querySelector<HTMLDivElement>('#ld-bg')
const loadingFill = document.querySelector<HTMLDivElement>('#ld-fill')
const loadingStage = document.querySelector<HTMLSpanElement>('#ld-stage')
const loadingCount = document.querySelector<HTMLSpanElement>('#ld-count')
const loadingTip = document.querySelector<HTMLDivElement>('#ld-tip')
if (!canvas || !status || !loading || !loadingBg || !loadingFill || !loadingStage || !loadingCount || !loadingTip) {
  throw new Error('缺少 canvas / status / loading 节点')
}

interface Tier {
  name: string
  initial?: boolean
  files: string[]
}

interface Manifest {
  mode: 'stream' | 'all'
  boot: string[]
  tiers: Tier[]
}

// HTTP/1.1 下浏览器对同源只开 6 条连接，再高也只是排队；4→6 让 64 个文件
// 从 16 波降到 11 波（与 index.html 的两个 preload 配合，大文件先进队）
const CONCURRENCY = 6
const RETRY = 2
// 跨线程写入探针：Lua 启动后看自己能不能读到这个文件（见 docs/asset-streaming.md）
const PROBE_FILE = '/__pvz_stream_probe'

// 存档镜像：运行时实例化后就一直拿着它，Lua 的 [SAVE-OK] 与页面隐藏时都要读 MEMFS
let runtimeModule: SolunaModule | null = null
// 落盘标记会成串来（音量滑条拖动、连续结算），攒一下再写 localStorage
let saveTimer: number | undefined
function scheduleSaveFlush(): void {
  if (saveTimer !== undefined) {
    return
  }
  saveTimer = window.setTimeout(() => {
    saveTimer = undefined
    flushNow()
  }, 120)
}
function flushNow(): void {
  if (runtimeModule) {
    flushSave(runtimeModule)
  }
}
// 关页/切后台时最后一刷：Lua 侧也可能刚写完就来不及等 debounce
window.addEventListener('pagehide', flushNow)
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'hidden') {
    flushNow()
  }
})
// 首屏贴士：轮播只是让等待有东西看，不参与任何逻辑
const TIPS = [
  '给豌豆射手一点阳光…',
  '坚果墙正在排队进场',
  '割草机检查完毕',
  '樱桃炸弹已就位，别靠太近',
  '僵尸还在路上打伞',
]

const base = new URL(import.meta.env.BASE_URL, window.location.href)

function setStatus(text: string): void {
  status!.textContent = text
}

function setHint(text: string): void {
  if (!hint) {
    return
  }
  hint.textContent = text
  hint.hidden = text === ''
}

/** 首屏进度：done/total 是文件数；stage 是这一阶段在做什么 */
function setProgress(done: number, total: number, stage?: string): void {
  const ratio = total > 0 ? Math.max(0, Math.min(1, done / total)) : 0
  loadingFill!.style.width = `${(ratio * 100).toFixed(1)}%`
  loadingCount!.textContent = total > 0 ? `${done} / ${total}` : '0 / 0'
  if (stage) {
    loadingStage!.textContent = stage
  }
}

// 启动/收尾阶段文件数不再变，用 boot 总数显示，别把计数重置成 1 / 1
let bootTotal = 0

let tipTimer: number | undefined
let tipIndex = Math.floor(Math.random() * TIPS.length)

function startTips(): void {
  loadingTip!.textContent = TIPS[tipIndex % TIPS.length]
  tipTimer = window.setInterval(() => {
    tipIndex += 1
    loadingTip!.textContent = TIPS[tipIndex % TIPS.length]
  }, 4500)
}

/** 首屏背景图先用 <img> 拉好再上屏，避免「先花一块再变图」的闪烁 */
function initLoadingArt(): void {
  const url = new URL('loading/bg.webp', base).href
  const image = new Image()
  image.onload = () => {
    loadingBg!.style.backgroundImage = `url("${url}")`
  }
  image.src = url
}

/** soluna 已经出图：整块淡出后从 DOM 里摘掉，避免继续吃合成层 */
function finishLoading(): void {
  if (tipTimer) {
    window.clearInterval(tipTimer)
    tipTimer = undefined
  }
  setProgress(bootTotal, bootTotal, '进入草坪…')
  loading!.classList.add('is-hidden')
  window.setTimeout(() => loading!.remove(), 500)
}

function fail(error: unknown): void {
  const text = `启动失败：${error instanceof Error ? error.message : String(error)}`
  console.error(error)
  showFailure(text)
}

/** Lua 侧已兜底的失败：帧循环没死，错误条提示好后刷新就能重来 */
function showFailure(text: string): void {
  setStatus(`${text}\n修好后按 F5 重新加载。`)
  loadingStage!.textContent = '启动失败'
}

// 运行期报错标记，与 src/boot/guard.lua 的 kind 对齐。用独立的 -ERR 命名空间，
// 不和 src/app.lua 的 PVZ_FRAME_TRACE 逐帧打点 [FRAME] 撞车。这类错误已经被
// Lua 侧就地兜住（这一帧/这次输入跳过，帧循环继续），所以只提示、不拦截。
const RUNTIME_ERROR = /\[(FRAME|INPUT|QUIT)-ERR\]/
// 退出游戏的标记（src/platform.lua）：成功请求退出，不是报错，所以不走 -ERR 命名空间
const QUIT = /\[QUIT\]/

// Lua 服务的 print 会被 ltask 日志服务加 `[时间][INFO ]` 前缀（见
// 3rd/soluna/src/writelog.c），所以标记都不在行首（控制台那行前面还会再带我们加的
// `[lua]`）：只能按「行内出现」匹配，用 startsWith 的话错误条永远不会显示。
function marker(text: string, pattern: RegExp): string | null {
  const at = text.search(pattern)
  return at < 0 ? null : text.slice(at)
}

function runtimeError(text: string): void {
  const line = (marker(text, RUNTIME_ERROR) ?? text).split('\n', 1)[0]
  setStatus(`${line}\n运行出错，已跳过这一帧/这次输入；按 F5 重新加载。`)
}

// 设置页「退出游戏」（src/platform.lua）：`window.close()` 只对「脚本自己 window.open()
// 出来的」窗口有效，用户手动打开的标签页会被浏览器拒绝（控制台那行 SecurityError 属
// 正常现象，没有哪个 JS 接口能绕过）。所以关不掉时切到一张结束页：画面和 BGM 都停住，
// 玩家自己关标签页即可，不再出现「提示条盖在还在跑的游戏上」。
function showQuitScreen(): void {
  if (document.getElementById('quit')) {
    return
  }
  const card = document.createElement('div')
  card.className = 'quit-card'
  const title = document.createElement('h1')
  title.textContent = '游戏已退出'
  const line = document.createElement('p')
  line.textContent = '可以直接关闭这个标签页。'
  const en = document.createElement('p')
  en.className = 'quit-en'
  en.textContent = 'You can close this tab now.'
  card.append(title, line, en)
  const screen = document.createElement('div')
  screen.id = 'quit'
  screen.append(card)
  document.body.append(screen)
  document.title = '已退出 · 植物大战僵尸'
}

function requestQuit(): void {
  window.close()
  // close 成功时页面已经没了，定时器不会执行；还在就说明被拦了
  window.setTimeout(showQuitScreen, 300)
}

async function readManifest(): Promise<Manifest> {
  const response = await fetch(new URL('game/manifest.json', base))
  if (!response.ok) {
    throw new Error(`game/manifest.json: HTTP ${response.status}（先跑 pnpm run prepare:runtime）`)
  }
  const data = await response.json() as Manifest | string[]
  if (Array.isArray(data)) {
    // 老格式：不分层，全部算 boot
    return { mode: 'all', boot: data, tiers: [] }
  }
  return {
    mode: data.mode === 'all' ? 'all' : 'stream',
    boot: data.boot ?? [],
    tiers: data.tiers ?? [],
  }
}

/** `?pvz_stream=0&pvz_atlas_trace=1` → `{ PVZ_STREAM: '0', PVZ_ATLAS_TRACE: '1' }` */
function queryEnv(): Record<string, string> {
  const env: Record<string, string> = {}
  new URLSearchParams(window.location.search).forEach((value, key) => {
    const name = key.toUpperCase()
    if (name.startsWith('PVZ_')) {
      env[name] = value === '' ? '1' : value
    }
  })
  return env
}

async function fetchOne(path: string): Promise<RuntimeFile> {
  let lastError: unknown
  for (let attempt = 0; attempt <= RETRY; attempt += 1) {
    try {
      // credentials: 'omit' 必须与 index.html 里 <link rel=preload as=fetch crossorigin=anonymous>
      // 对齐，否则预加载的响应不会被这里复用，大文件（字体、植物表）要下两遍。
      const response = await fetch(new URL(`game/${path}`, base), { credentials: 'omit' })
      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`)
      }
      return { path, data: new Uint8Array(await response.arrayBuffer()) }
    }
    catch (error) {
      lastError = error
      await new Promise(resolve => setTimeout(resolve, 200 * (attempt + 1)))
    }
  }
  throw new Error(`${path}: ${lastError instanceof Error ? lastError.message : String(lastError)}`)
}

/** 并发拉一批文件；onFile/onDone 用于边到边写 MEMFS 与刷新进度 */
async function fetchBatch(
  list: string[],
  hooks?: {
    onFile?: (file: RuntimeFile) => void
    onDone?: (done: number, total: number) => void
  },
): Promise<RuntimeFile[]> {
  const out: RuntimeFile[] = []
  let next = 0
  let done = 0
  const worker = async (): Promise<void> => {
    for (;;) {
      const i = next
      next += 1
      if (i >= list.length) {
        return
      }
      const file = await fetchOne(list[i])
      out[i] = file
      hooks?.onFile?.(file)
      done += 1
      hooks?.onDone?.(done, list.length)
    }
  }
  const n = Math.min(CONCURRENCY, list.length)
  await Promise.all(Array.from({ length: n }, () => worker()))
  return out
}

/** 后台预取：按层顺序，每个文件到了就写进 MEMFS（Lua 侧用「文件存在」判断就绪） */
async function pump(module: SolunaModule, tiers: Tier[]): Promise<void> {
  for (const tier of tiers) {
    const total = tier.files.length
    try {
      await fetchBatch(tier.files, {
        onFile: file => writeFiles(module, [file]),
        onDone: done => setHint(`后台加载 ${tier.name} ${done}/${total}`),
      })
    }
    catch (error) {
      // 单个文件重试后仍失败：跳过这一层，Lua 侧等超时后降级，不影响已缓存的部分
      console.warn('[assets] 后台加载失败', tier.name, error)
      setHint(`后台加载失败：${tier.name}`)
    }
  }
  setHint('缓存就绪')
  window.setTimeout(() => setHint(''), 4000)
}

async function main(): Promise<void> {
  // 移动端竖屏门要在加载卡片之前就在：手机竖着拿时先提示横屏，别让玩家等完几十 MB
  installMobileShell()
  initLoadingArt()
  startTips()
  setProgress(0, 0, '正在读取清单…')

  const env: Record<string, string> = { ...queryEnv(), ...SAVE_ENV }
  let manifest = await readManifest()
  // `?pvz_stream=0` 的**双保险**：Module.ENV 能不能达 Lua 由 emscripten 决定，
  // 这里直接把它变成「单层清单」——所有 tier 文件都进 boot、不预取。即使 Lua 侧
  // 仍以为开着，门控也会因为文件全在而立即放行。
  const forcedFull = manifest.mode === 'stream' && env.PVZ_STREAM === '0'
  if (forcedFull) {
    manifest = {
      mode: 'all',
      boot: [...manifest.boot, ...manifest.tiers.flatMap(tier => tier.files)],
      tiers: [],
    }
  }
  // 全量模式下计数会变成全部文件（boot + 所有预取层），在加载页上写明原因，
  // 免得看到 161 以为是拆分失效（它只是 ?pvz_stream=0 / mode=all 的回退口径）
  const fileStage = manifest.mode === 'all'
    ? (forcedFull ? '全量模式（?pvz_stream=0）：先下载全部素材' : '全量模式：先下载全部素材')
    : '正在加载游戏文件'
  setProgress(0, manifest.boot.length, fileStage)
  bootTotal = manifest.boot.length
  const boot = await fetchBatch(manifest.boot, {
    onDone: (done, total) => setProgress(done, total, fileStage),
  })

  setProgress(bootTotal, bootTotal, '正在启动运行时…')
  await startSoluna({
    runtimeUrl: new URL('runtime/soluna.js', base).href,
    baseUrl: new URL('runtime/', base),
    // pvzmat.wasm 是 extlua side module（材质 + 网络桥），main.game 的
    // extlua_preload 按 cpath 找它；文件由 prepare-runtime 打进清单的 bin/wasm/ 下。
    arguments: ['main.game', 'cpath=/bin/wasm/?.wasm'],
    canvas: canvas!,
    files: boot,
    env,
    onModule: (m) => {
      runtimeModule = m
      // 必须在 Lua 读档前把浏览器里的旧档写回 MEMFS（preRun 就在启动前）
      restoreSave(m)
      if (manifest.mode === 'stream') {
        // 告诉 Lua「主线程能在启动之后写文件」；它读不到会在 2s 内报错并降级，
        // 而不是让玩家对着进度条等到 60s 超时
        m.FS.writeFile(PROBE_FILE, new Uint8Array([1]))
      }
    },
    onError: fail,
    onLog: (text) => {
      console.log('[lua]', text)
      // src/main.lua 把启动期错误兜底成一行 [BOOT]，这里直接上屏：不用开 DevTools
      // 也能知道为什么起不来（wasm 里 print 是唯一的跨层通道）
      const boot = marker(text, /\[BOOT\]\s*/)
      if (boot) {
        // [BOOT] 文案自带「启动失败：」，别再让 fail() 拼一次前缀
        showFailure(boot.replace(/^\[BOOT\]\s*/, ''))
        console.error(boot)
        return
      }
      // 运行期（每帧绘制 / 输入）的报错见 src/boot/guard.lua，同样走 print 上屏
      if (RUNTIME_ERROR.test(text)) {
        runtimeError(text)
        return
      }
      // 退出游戏：Lua 侧在 Web 上只能发标记，真正关页面由这里做
      if (QUIT.test(text)) {
        flushNow()
        requestQuit()
        return
      }
      // 存档落盘：[SAVE-OK] 由 src/save.lua 打出，这里镜像到 localStorage
      if (SAVE_MARKER.test(text)) {
        scheduleSaveFlush()
      }
    },
  })
  finishLoading()

  // 显式标注：runtimeModule 在 preRun 回调里才赋值，让 TS 别把这里收窄成 null
  const started: SolunaModule | null = runtimeModule
  if (started && manifest.mode === 'stream' && manifest.tiers.length > 0) {
    void pump(started, manifest.tiers).catch((error) => {
      console.warn('[assets] 后台加载中断', error)
      setHint('')
    })
  }
}

main().catch(fail)
