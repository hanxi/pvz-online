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
const MAX_AUTO_ATTEMPTS = 3

type FullscreenDocument = Document & {
  webkitFullscreenElement?: Element | null
}

type FullscreenElement = HTMLElement & {
  webkitRequestFullscreen?: () => Promise<void> | void
}

type LockableOrientation = {
  lock?: (orientation: 'landscape') => Promise<void>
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
async function lockLandscape(): Promise<boolean> {
  const orientation = orientationApi()
  if (!orientation?.lock) {
    return false
  }
  try {
    await orientation.lock('landscape')
    return true
  }
  catch {
    return false
  }
}

export function installMobileShell(): void {
  const hint = document.querySelector<HTMLDivElement>('#rotate')
  if (!hint) {
    return
  }
  const hintEl = hint
  const text = document.querySelector<HTMLSpanElement>('#rotate-text')
  const go = document.querySelector<HTMLButtonElement>('#rotate-go')
  const close = document.querySelector<HTMLButtonElement>('#rotate-skip')
  const canvas = document.querySelector<HTMLCanvasElement>('#canvas')

  const touch = window.matchMedia(COARSE).matches || navigator.maxTouchPoints > 0
  const portraitQuery = window.matchMedia(PORTRAIT)
  const canFullscreen = fullscreenAvailable()
  // `?pvz_rotate=1` 无条件显示提示（桌面排查样式用），`?pvz_rotate=0` 关掉
  const rotateFlag = new URLSearchParams(location.search).get('pvz_rotate')
  const forced = rotateFlag === null ? null : rotateFlag !== '0'
  let locked = false
  let attempts = 0
  let dismissed = false

  // 不支持全屏的平台（iOS Safari）只在顶部说一句实话，不给做不了事的按钮
  if (!canFullscreen) {
    if (go) {
      go.hidden = true
    }
    if (text) {
      text.textContent = '把手机横过来，画面更完整'
    }
  }

  // 媒体查询是老浏览器的兜底：个别 WebView 不触发 orientation 查询变化
  const isPortrait = (): boolean => portraitQuery.matches || window.innerHeight > window.innerWidth

  function sync(): void {
    const wanted = forced ?? (touch && attempts > 0 && !locked && isPortrait())
    hintEl.hidden = !(wanted && !dismissed)
  }

  // manual=true：用户点的「全屏横屏」，不受自动重试上限约束
  async function enterLandscape(manual: boolean): Promise<void> {
    if (!manual && attempts >= (canFullscreen ? MAX_AUTO_ATTEMPTS : 1)) {
      return
    }
    attempts += 1
    await requestFullscreen()
    locked = await lockLandscape()
    sync()
  }

  // 第一次抬手时静默切横屏：全屏与方向锁都必须在用户手势里发起，而抬手比按下更安全
  // （按下就切的话，这一次按下的 mouse_up 会落在已经变形的坐标上，按钮可能白按一下）
  document.addEventListener('touchend', () => {
    if (locked || dismissed) {
      return
    }
    void enterLandscape(false)
  }, { capture: true, passive: true })

  go?.addEventListener('click', () => {
    void enterLandscape(true)
  })
  close?.addEventListener('click', () => {
    dismissed = true
    sync()
  })

  // 老 Safari 的 MediaQueryList 只有 addListener：这时靠下面的 orientationchange/resize 兜底
  if (portraitQuery.addEventListener) {
    portraitQuery.addEventListener('change', sync)
  }
  window.addEventListener('orientationchange', sync)
  window.addEventListener('resize', sync)
  document.addEventListener('fullscreenchange', () => {
    // 退出全屏时浏览器会同时释放方向锁，得从头再来
    if (!fullscreenElement()) {
      locked = false
    }
    sync()
  })

  // iOS 的双指缩放（gesturestart）不受 touch-action 管，单独拦住；长按弹菜单同理
  document.addEventListener('gesturestart', event => event.preventDefault(), { passive: false })
  canvas?.addEventListener('contextmenu', event => event.preventDefault())

  sync()
}
