// 移动端外壳：自动横屏（全屏 + 方向锁）+ 手势兜底。
//
// 版面是 1920×1080 横版（src/config.lua 的 design），Canvas 按「等比缩放 + letterbox」
// 映射（src/view/canvas.lua）。目标是玩家什么都不用做：
//   * 触屏设备在第一次抬手（touchend，仍在用户手势里）静默申请全屏并锁横屏方向；
//     Android Chrome 会直接转成横屏铺满，失败还会在下次抬手重试（最多 3 次）；
//   * iOS Safari 没有全屏 API、也没有非视频的方向锁，这时画面在竖屏里还是中间一条：
//     才在顶部浮一条不拦输入的小提示（有全屏 API 才给「全屏横屏」按钮），可以关掉；
//   * 从主屏启动（PWA）时的方向由 public/manifest.json 的 orientation 决定
//     （prepare-runtime 生成），连这一步都省了。
//
// 触摸输入不在这里合成鼠标事件：sokol 把触摸发成 touch_begin / touch_moved / touch_end，
// 由 Lua 侧 src/app.lua 翻译成鼠标；sokol 在触摸回调里 preventDefault，浏览器不会再补发
// 兼容鼠标事件，所以两边不会重复触发一次。

const COARSE = '(pointer: coarse)'
const PORTRAIT = '(orientation: portrait)'
// 连续尝试的硬上限：锁不住方向的平台每次都会失败，没必要一直试
export type DisplayMode = 'landscape' | 'portrait'

type FullscreenDocument = Document & {
  webkitFullscreenElement?: Element | null
}

type FullscreenElement = HTMLElement & {
  webkitRequestFullscreen?: () => Promise<void> | void
}

type LockableOrientation = {
  lock?: (orientation: DisplayMode) => Promise<void>
}

// screen.orientation 在各浏览器 lib 里的声明不一致（lock 是 Android Chrome 扩展），
// 这里只取实际用到的那个方法
function orientationApi(): LockableOrientation | undefined {
  return (screen as unknown as { orientation?: LockableOrientation }).orientation
}

function fullscreenElement(): Element | null {
  const doc = document as FullscreenDocument
  return doc.fullscreenElement ?? doc.webkitFullscreenElement ?? null
}

/** iOS Safari 只有 <video> 能全屏，没有 Element.requestFullscreen */
function fullscreenAvailable(): boolean {
  const element = document.documentElement as FullscreenElement
  return Boolean(element.requestFullscreen || element.webkitRequestFullscreen)
}

/** 申请全屏（best-effort）：iOS Safari 与未授权的 iframe 会直接失败，返回 false */
async function requestFullscreen(): Promise<boolean> {
  if (fullscreenElement()) {
    return true
  }
  const element = document.documentElement as FullscreenElement
  try {
    if (element.requestFullscreen) {
      await element.requestFullscreen({ navigationUI: 'hide' })
    }
    else if (element.webkitRequestFullscreen) {
      await element.webkitRequestFullscreen()
    }
    else {
      return false
    }
  }
  catch {
    return false
  }
  return fullscreenElement() !== null
}

/** 锁横屏方向（best-effort）：非全屏 / 桌面 / iOS 都会抛，返回 false */
async function lockOrientation(mode: DisplayMode): Promise<boolean> {
  const orientation = orientationApi()
  if (!orientation?.lock) {
    return false
  }
  try {
    await orientation.lock(mode)
    return true
  }
  catch {
    return false
  }
}

export function installMobileShell(): { setMode: (mode: DisplayMode) => void } {
  const hint = document.querySelector<HTMLDivElement>('#rotate')
  const text = document.querySelector<HTMLSpanElement>('#rotate-text')
  const go = document.querySelector<HTMLButtonElement>('#rotate-go')
  const close = document.querySelector<HTMLButtonElement>('#rotate-skip')
  const canvas = document.querySelector<HTMLCanvasElement>('#canvas')
  const touch = window.matchMedia(COARSE).matches || navigator.maxTouchPoints > 0
  const portraitQuery = window.matchMedia(PORTRAIT)
  const canFullscreen = fullscreenAvailable()
  const rotateFlag = new URLSearchParams(location.search).get('pvz_rotate')
  const forced = rotateFlag === null ? null : rotateFlag !== '0'
  let mode: DisplayMode = 'landscape'
  let dismissed = false
  let generation = 0

  function sync(): void {
    const portrait = window.innerHeight > window.innerWidth
    const mismatch = portrait !== (mode === 'portrait')
    if (hint) hint.hidden = !((forced ?? (touch && mismatch)) && !dismissed)
    if (text) text.textContent = mode === 'portrait'
      ? '已选择竖版，可转动设备或在设置中切换'
      : '已选择横版，可在设置中切换竖版'
    if (go) {
      go.hidden = !canFullscreen
      go.textContent = mode === 'portrait' ? '全屏竖版' : '全屏横版'
    }
  }

  async function applyOrientation(manual: boolean): Promise<void> {
    const current = generation
    const selected = mode
    // 全屏只由显式按钮申请；日志桥不是浏览器认可的用户授权手势。
    if (manual) await requestFullscreen()
    if (current !== generation) return
    if (fullscreenElement()) {
      const locked = await lockOrientation(selected)
      if (current !== generation) return
      if (!locked) console.info('[display] 方向锁不可用，保留所选布局')
    }
    sync()
  }

  function setMode(selected: DisplayMode): void {
    mode = selected
    generation += 1
    dismissed = false
    document.documentElement.dataset.displayMode = selected
    sync()
    void applyOrientation(false)
  }

  go?.addEventListener('click', () => { void applyOrientation(true) })
  close?.addEventListener('click', () => { dismissed = true; sync() })
  if (portraitQuery.addEventListener) portraitQuery.addEventListener('change', sync)
  window.addEventListener('orientationchange', sync)
  window.addEventListener('resize', sync)
  document.addEventListener('fullscreenchange', sync)
  document.addEventListener('gesturestart', event => event.preventDefault(), { passive: false })
  canvas?.addEventListener('contextmenu', event => event.preventDefault())
  sync()
  return { setMode }
}
