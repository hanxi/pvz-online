// 把「预构建的 soluna 运行时」和「游戏运行时文件」拷进 public/，供 vite 直接静态托管。
//
//   public/runtime/<版本>/**        ← 3rd/soluna 的 emcc 产物（可用 env 覆盖）
//   public/game/content/**          ← 按内容版本化，Lua 文件路径由清单映射
//   public/game/manifest.json       ← 首屏、按需资源和版本化 URL
//
// manifest 的分层来自 build/stream_plan.json（tools/atlas_plan.py 产出）：
//   { mode: "stream"|"all", tiers: [{ name, initial, files }] }
// mode=all（或没有这个文件）时全部算 boot，行为与改动前一致。
// tier 里出现但站点上没有的文件会直接报错：它既不在 boot 也不在 tiers，
// 运行时永远等不到，属于必须构建期暴露的错误。
//
// 运行时来源两种写法：
//   SOLUNA_RUNTIME_DIR=<目录>              整目录拷贝（pthread 版还会产出 *.worker.js）
//   SOLUNA_JS_PATH=<js> SOLUNA_WASM_PATH=<wasm>   只拷两个文件

// 不参与 C/Lua 编译：emcc 构建属于 3rd/soluna，见 platform/web/README.md。
import { createHash } from 'node:crypto'
import { copyFile, mkdir, readFile, readdir, rename, rm, stat, writeFile } from 'node:fs/promises'
import path from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

const websiteDir = path.resolve(fileURLToPath(new URL('..', import.meta.url)))
const rootDir = path.resolve(websiteDir, '../..')
const runtimeDir = path.join(websiteDir, 'public', 'runtime')
const gameDir = path.join(websiteDir, 'public', 'game')

// 运行时需要的最小文件集（build/ 与 gen/ 是 make 生成物，已 gitignore）
const GAME_ENTRIES = [
  'main.game',
  'src',
  'gen',
  // src/save.lua 运行期 require "3rd.jsonlua.json"；只带一个自包含文件，
  // 不要把整个 submodule（含 test/ 的几百个 fixture）塞进站点包
  '3rd/jsonlua/json.lua',
  // 系统字体优先；Web 读不到系统字体，只带 make font 裁出的 Noto 小字库
  'build/fonts/NotoSansSC-Regular.ttf',
  // sounds.dl 里的 filename 相对工程根（assets/audio/bgm/*.ogg），早先只拷了
  // build/audio，浏览器里 BGM/音效全静音；音频文件必须一起进站点。
  'assets/audio',
  'build/atlas',
  'build/audio',
  'build/parts',
  // wasm side module（材质 + 网络桥），由工程根 make.lua 产出；
  // main.ts 用 cpath=/bin/wasm/?.wasm 让 extlua_preload 找到它
  'bin/wasm/pvzmat.wasm',
]

// build/parts 只是 tools/anim_review.py 的部件图缓存，默认管线不产出；有就带上，没有跳过。
const OPTIONAL_ENTRIES = new Set(['build/parts'])
// build/atlas 下的清单/预算（parts_plan.json 等）是构建元数据，运行时用不到，
// 不要跟着进 manifest（否则它们会整整齐齐落在 boot 里）。
// 骨架按流式包聚合成 gen/rigs/tier_<包>.lua 给运行时；逐实体的 gen/rigs/<Key>.lua
// 只给离线工具（audit_rigs / anim_review / seam_scan）用，不进站点。
function skipFile(file) {
  if (file.startsWith('build/atlas/') && file.endsWith('.json')) {
    return true
  }
  const base = path.posix.basename(file)
  return file.startsWith('gen/rigs/') && !base.startsWith('tier_')
}

function resolveFromRoot(name, fallback) {
  const configured = process.env[name]
  if (!configured) {
    return path.join(rootDir, fallback)
  }
  return path.isAbsolute(configured) ? configured : path.resolve(rootDir, configured)
}

async function exists(target) {
  try {
    await stat(target)
    return true
  }
  catch {
    return false
  }
}

async function walk(baseDir, relative = '') {
  const current = path.join(baseDir, relative)
  const entries = await readdir(current, { withFileTypes: true })
  const files = []
  for (const entry of entries) {
    const next = path.posix.join(relative, entry.name)
    if (entry.isDirectory()) {
      files.push(...await walk(baseDir, next))
    }
    else {
      files.push(next)
    }
  }
  return files
}

function contentHash(data) {
  return createHash('sha256').update(data).digest('hex').slice(0, 32)
}

async function versionRuntime() {
  const contents = []
  for (const file of (await walk(runtimeDir)).sort()) {
    contents.push([file, contentHash(await readFile(path.join(runtimeDir, file)))])
  }
  // Worker 用 import.meta.url 加载同目录的 JS，运行时整组共用一个版本。
  const version = contentHash(JSON.stringify(contents))
  const target = path.join(runtimeDir, version)
  const entries = await readdir(runtimeDir)
  await mkdir(target)
  for (const entry of entries) {
    await rename(path.join(runtimeDir, entry), path.join(target, entry))
  }
  return `runtime/${version}/`
}

// 整目录拷贝：emcc 4.x 的 pthread 构建除 soluna.js/soluna.wasm 外还会产出
// soluna.worker.js，漏拷它浏览器端会在起线程时 404。.map 是调试用的，跳过。
async function copyRuntimeDir() {
  const dir = resolveFromRoot('SOLUNA_RUNTIME_DIR', '')
  if (!await exists(dir)) {
    throw new Error(`缺少运行时目录：${dir}（用 emcc 构建 3rd/soluna，或改 SOLUNA_JS_PATH/SOLUNA_WASM_PATH）`)
  }
  const files = await walk(dir)
  for (const file of files) {
    if (file.endsWith('.map')) {
      continue
    }
    const target = path.join(runtimeDir, file)
    await mkdir(path.dirname(target), { recursive: true })
    await copyFile(path.join(dir, file), target)
  }
  for (const required of ['soluna.js', 'soluna.wasm']) {
    if (!await exists(path.join(runtimeDir, required))) {
      throw new Error(`运行时目录里没有 ${required}：${dir}`)
    }
  }
  return files.filter(file => !file.endsWith('.map')).length
}

// 首屏加载页的背景图：站点壳在 soluna 启动前就要显示，不能依赖 game/ 里的文件，
// 所以单独拷一份到 public/loading/。源素材取白天草坪（webp，200KB 量级）。
const LOADING_BG = 'assets/backgrounds/client/scenes/Day.webp'

async function copyLoadingArt() {
  const dir = path.join(websiteDir, 'public', 'loading')
  await rm(dir, { recursive: true, force: true })
  const source = path.join(rootDir, LOADING_BG)
  if (!await exists(source)) {
    process.stdout.write(`loading: 缺少 ${LOADING_BG}，首屏退回草坪渐变\n`)
    return false
  }
  await mkdir(dir, { recursive: true })
  await copyFile(source, path.join(dir, 'bg.webp'))
  return true
}

// side module 的输入是 clibs/ 与 make.lua：产物比它们旧说明没重编。旧模块会被静静
// 打进站点，浏览器端只报 "No preload extlua '<name>'"、整条渲染服务起不来，所以在
// 构建期就拦掉（Docker 的 side 段是先 COPY 再编，时间上不会误报）。
async function assertSideModuleFresh() {
  const wasm = path.join(rootDir, 'bin/wasm/pvzmat.wasm')
  if (!await exists(wasm)) {
    return
  }
  const built = (await stat(wasm)).mtimeMs
  let newest = 0
  for (const entry of ['clibs', 'make.lua']) {
    const source = path.join(rootDir, entry)
    if (!await exists(source)) {
      continue
    }
    const info = await stat(source)
    if (!info.isDirectory()) {
      newest = Math.max(newest, info.mtimeMs)
      continue
    }
    for (const file of await walk(source)) {
      newest = Math.max(newest, (await stat(path.join(source, file))).mtimeMs)
    }
  }
  if (newest > built) {
    throw new Error('bin/wasm/pvzmat.wasm 比 clibs/ 旧：先跑 make web-ext（否则站点缺新注册的 extlua 模块）')
  }
}

async function copyGameFiles(runtime) {
  const paths = []
  for (const entry of GAME_ENTRIES) {
    const source = path.join(rootDir, entry)
    if (!await exists(source)) {
      if (entry === 'bin/wasm/pvzmat.wasm') {
        throw new Error(`缺少 wasm side module：${source}（先跑 make web-ext）`)
      }
      if (OPTIONAL_ENTRIES.has(entry)) {
        continue
      }
      throw new Error(`缺少 ${entry}：${source}（先跑 make data assets rigs）`)
    }
    const info = await stat(source)
    if (info.isDirectory()) {
      for (const file of await walk(source)) {
        const rel = path.posix.join(entry, file)
        if (!skipFile(rel)) {
          paths.push(rel)
        }
      }
    }
    else {
      paths.push(entry)
    }
  }
  paths.sort()
  const manifest = await buildManifest(paths)
  const urls = {}
  for (const file of paths) {
    const data = await readFile(path.join(rootDir, file))
    // Cloudflare 按目录为 Lua / datalist 标 Content-Type，二进制继续用扩展名。
    const kind = /\.(lua|dl|game)$/.test(file) ? 'text' : 'files'
    const url = `content/${kind}/${contentHash(data)}/${file}`
    const target = path.join(gameDir, url)
    await mkdir(path.dirname(target), { recursive: true })
    await writeFile(target, data)
    urls[file] = url
  }
  await writeFile(path.join(gameDir, 'manifest.json'), `${JSON.stringify({ ...manifest, urls, runtime }, null, 2)}\n`)
  return { count: paths.length, manifest }
}

// 分层 manifest：boot 先等，其余按 tiers 顺序后台预取。
// 只要 stream_plan.json 是 stream 模式，被列进 tier 的文件就不进 boot
// （包括层聚合骨架与延迟字体）。
async function buildManifest(paths) {
  const planPath = path.join(rootDir, 'build', 'stream_plan.json')
  if (!await exists(planPath)) {
    return { mode: 'all', boot: paths, tiers: [] }
  }
  const plan = JSON.parse(await readFile(planPath, 'utf8'))
  const mode = plan.mode === 'all' ? 'all' : 'stream'
  if (mode === 'all') {
    return { mode, boot: paths, tiers: [] }
  }
  const known = new Set(paths)
  const deferred = new Set()
  const tiers = []
  const missing = []
  for (const tier of plan.tiers || []) {
    const files = []
    for (const file of tier.files || []) {
      if (!known.has(file)) {
        missing.push(`${tier.name}: ${file}`)
        continue
      }
      files.push(file)
      deferred.add(file)
    }
    if (files.length > 0) {
      tiers.push({ name: tier.name, initial: tier.initial === true, files })
    }
  }
  if (missing.length > 0) {
    throw new Error(`stream_plan 引用的文件不在站点里（先跑 make assets rigs）：\n  ${missing.slice(0, 8).join('\n  ')}${missing.length > 8 ? `\n  …共 ${missing.length} 个` : ''}`)
  }
  // 先拆音频（会往 deferred 里登记），再算 boot，顺序反了音频就会留在首屏
  const nextTiers = addAudioTiers(paths, tiers, deferred)
  const boot = paths.filter(file => !deferred.has(file))
  return { mode, boot, tiers: nextTiers }
}

// 音频拆出 boot：BGM 一共十几 MB，占原来首屏体积的 89%，等它就是在等黑屏。
//   audio     = 菜单曲 + 全部音效（1.4MB 量级，进菜单/选关就能响）
//   audio_bgm = 其余 BGM（Lua 选曲时请求，audio.tick 会重试接上）
// 插在 cards 之后：选关卡面比音乐更要紧，但音乐也别等到所有战斗包都下完。
function addAudioTiers(paths, tiers, deferred) {
  const head = []
  const tail = []
  for (const file of paths) {
    if (!file.startsWith('assets/audio/')) {
      continue
    }
    if (file === 'assets/audio/bgm/menu.ogg' || file.startsWith('assets/audio/sfx/')) {
      head.push(file)
    }
    else {
      tail.push(file)
    }
    deferred.add(file)
  }
  const out = tiers.slice()
  const insertAt = out.length > 0 ? 1 : 0
  if (head.length > 0) {
    out.splice(insertAt, 0, { name: 'audio', initial: false, files: head })
  }
  if (tail.length > 0) {
    out.push({ name: 'audio_bgm', initial: false, files: tail })
  }
  return out
}

async function copyDeployHeaders() {
  // Cloudflare Pages 的响应头文件（COOP/COEP + 压缩/缓存规则）。public/ 是生成 目录，
  // 源文件放在 platform/web/_headers，这里拷过去，dist/_headers 会被 Pages 读取；
  // nginx 托管用不到它（头在 docker/nginx.conf），两处口径要一起改。
  await copyFile(path.join(websiteDir, '_headers'), path.join(websiteDir, 'public', '_headers'))
}

// 主屏启动（PWA）的形态与方向：Android 直接按 orientation 启动，iOS 16.4+ 的主屏
// Web App 也读它（Safari 标签页里没有全屏/方向锁，只能靠 mobile.ts 的提示）。
// 文件名用 .json：静态托管/nginx 默认就把它当 application/json，不会被当附件下载。
async function writeWebAppManifest() {
  const publicDir = path.join(websiteDir, 'public')
  const icons = [192, 512].map(size => ({
    src: `icon-${size}.png`, sizes: `${size}x${size}`, type: 'image/png',
  }))
  for (const file of ['icon.svg', ...icons.map(icon => icon.src)]) {
    await copyFile(path.join(rootDir, 'platform', 'branding', file), path.join(publicDir, file))
  }
  const manifest = {
    name: '植物大战僵尸 · Soluna',
    short_name: '植物大战僵尸',
    lang: 'zh-CN',
    start_url: './',
    scope: './',
    display: 'fullscreen',
    orientation: 'landscape',
    background_color: '#0a1a0a',
    theme_color: '#0a1a0a',
    icons,
  }
  const file = path.join(publicDir, 'manifest.json')
  await writeFile(file, `${JSON.stringify(manifest, null, 2)}\n`)
}

async function main() {
  await assertSideModuleFresh()
  await rm(runtimeDir, { recursive: true, force: true })
  await rm(gameDir, { recursive: true, force: true })
  await mkdir(runtimeDir, { recursive: true })
  let runtimeCount
  if (process.env.SOLUNA_RUNTIME_DIR) {
    runtimeCount = await copyRuntimeDir()
  }
  else {
    const solunaJs = resolveFromRoot('SOLUNA_JS_PATH', '3rd/soluna/bin/emcc/release/soluna.js')
    const solunaWasm = resolveFromRoot('SOLUNA_WASM_PATH', '3rd/soluna/bin/emcc/release/soluna.wasm')
    if (!await exists(solunaJs)) {
      throw new Error(`缺少 soluna.js：${solunaJs}（用 emcc 构建 3rd/soluna，或设 SOLUNA_JS_PATH）`)
    }
    if (!await exists(solunaWasm)) {
      throw new Error(`缺少 soluna.wasm：${solunaWasm}（同上，或设 SOLUNA_WASM_PATH）`)
    }
    await copyFile(solunaJs, path.join(runtimeDir, 'soluna.js'))
    await copyFile(solunaWasm, path.join(runtimeDir, 'soluna.wasm'))
    runtimeCount = 2
  }

  const runtime = await versionRuntime()
  const { count, manifest } = await copyGameFiles(runtime)
  const hasLoading = await copyLoadingArt()
  await copyDeployHeaders()
  await writeWebAppManifest()
  process.stdout.write(`runtime: ${runtime}（${runtimeCount} files）  game: ${count} files（mode ${manifest.mode}，boot ${manifest.boot.length}，${manifest.tiers.length} 个延迟层）  loading: ${hasLoading ? '有 背景图' : '无背景图'}  deploy: _headers + manifest.json\n`)
}

main().catch((error) => {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`)
  process.exitCode = 1
})
