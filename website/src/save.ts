// 存档镜像：Lua 侧（src/save.lua）照旧读写 MEMFS 的 /save.json，站点壳把这份文件
// 同步到浏览器 localStorage，刷新后先灌回去再启动 Lua。
//
// 为什么不用 Emscripten 的 IDBFS：它的首次 load 是异步的，而 soluna 没有导出
// noInitialRun / callMain，要让 Lua 等 IndexedDB 读完就得改引擎（见 AGENTS.md 的
// Soluna 改动原则）。存档只有几 KB，localStorage 是同步 API，读写都不存在竞态：
//   * 启动前 restoreSave 在 preRun 里同步写进 MEMFS，Lua 起来时看到的已经是旧档；
//   * Lua 每次落盘成功打一行 [SAVE-OK]("见 src/save.lua 的 PVZ_SAVE_STORE")，
//     壳侧读到就把文件读回 localStorage。
// 隐私模式 / 存储被禁用时 localStorage 会抛错：只告警，游戏照常跑，只是不持久。
import type { SolunaModule } from './runtime'

/** Lua 侧 Save.PATH，wasm 的工作目录是 MEMFS 根 */
const SAVE_PATH = '/save.json'
/** 浏览器存储的键：带前缀，避免和同源的其他页面撞车 */
const SAVE_KEY = 'pvz.save.json'
/** src/save.lua 落盘成功后的标记（ltask 日志会加时间前缀，只能按行内匹配） */
export const SAVE_MARKER = /\[SAVE-OK\]/

/** 让 Lua 侧知道要打落盘标记；由 main.ts 并入 Module.ENV */
export const SAVE_ENV = { PVZ_SAVE_STORE: '1' }

function warn(what: string, error: unknown): void {
  const text = error instanceof Error ? error.message : String(error)
  console.warn(`[save] ${what}`, text)
}

/** 把浏览器里的旧档灌进 MEMFS；必须在 Lua 启动前调用（runtime.ts 的 preRun） */
export function restoreSave(module: SolunaModule): void {
  let raw: string | null = null
  try {
    raw = window.localStorage.getItem(SAVE_KEY)
  }
  catch (error) {
    warn('localStorage 不可用，本次不读旧档', error)
    return
  }
  if (!raw) {
    return
  }
  try {
    module.FS.writeFile(SAVE_PATH, raw)
  }
  catch (error) {
    warn('旧档写入 MEMFS 失败', error)
  }
}

/**
 * 把 MEMFS 里的 save.json 镜像到 localStorage。
 * 文件还不存在（这一局没触发过落盘）时什么都不做：别用空档覆盖玩家已有的存档。
 */
export function flushSave(module: SolunaModule): boolean {
  try {
    if (!module.FS.analyzePath(SAVE_PATH).exists) {
      return false
    }
    const raw = module.FS.readFile(SAVE_PATH, { encoding: 'utf8' })
    window.localStorage.setItem(SAVE_KEY, typeof raw === 'string' ? raw : new TextDecoder().decode(raw))
    return true
  }
  catch (error) {
    warn('存档镜像失败', error)
    return false
  }
}
