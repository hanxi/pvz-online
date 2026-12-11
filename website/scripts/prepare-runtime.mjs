// 把「预构建的 soluna 运行时」和「游戏运行时文件」拷进 public/，供 vite 直接静态托管。
//
//   public/runtime/**               ← 3rd/soluna 的 emcc 产物（可用 env 覆盖）
//   public/game/**                  ← main.game + src + gen + build + assets/fonts
//   public/game/manifest.json       ← 文件清单，浏览器按清单逐个 fetch 后写进 MEMFS
//
// 运行时来源两种写法：
//   SOLUNA_RUNTIME_DIR=<目录>              整目录拷贝（pthread 版还会产出 *.worker.js）
//   SOLUNA_JS_PATH=<js> SOLUNA_WASM_PATH=<wasm>   只拷两个文件

// 不参与 C/Lua 编译：emcc 构建属于 3rd/soluna，见 website/README.md。
import { copyFile, mkdir, readdir, rm, stat, writeFile } from 'node:fs/promises'
import path from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

const websiteDir = path.resolve(fileURLToPath(new URL('..', import.meta.url)))
const rootDir = path.resolve(websiteDir, '..')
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
  'assets/fonts',
  'build/atlas',
  'build/audio',
  'build/parts',
  // wasm side module（材质 + 网络桥），由工程根 make.lua 产出；
  // main.ts 用 cpath=/bin/wasm/?.wasm 让 extlua_preload 找到它
  'bin/wasm/pvzmat.wasm',
]

// build/parts 只是 tools/anim_review.py 的部件图缓存，默认管线不产出；有就带上，没有跳过。
const OPTIONAL_ENTRIES = new Set(['build/parts'])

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

async function copyGameFiles() {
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
        paths.push(path.posix.join(entry, file))
      }
    }
    else {
      paths.push(entry)
    }
  }
  paths.sort()
  for (const file of paths) {
    const target = path.join(gameDir, file)
    await mkdir(path.dirname(target), { recursive: true })
    await copyFile(path.join(rootDir, file), target)
  }
  await writeFile(path.join(gameDir, 'manifest.json'), `${JSON.stringify(paths, null, 2)}\n`)
  return paths.length
}

async function main() {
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

  const count = await copyGameFiles()
  process.stdout.write(`runtime: ${path.relative(websiteDir, runtimeDir)}（${runtimeCount} files）  game: ${count} files\n`)
}

main().catch((error) => {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`)
  process.exitCode = 1
})
