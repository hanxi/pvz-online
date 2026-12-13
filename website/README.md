# website

soluna wasm 的浏览器外壳。站点只加载**预构建**运行时和游戏文件，不参与 C/Lua 编译。

## 前置

```sh
make data assets rigs   # gen/ 与 build/（gitignore 的生成物）
make web-ext            # bin/wasm/pvzmat.wasm（材质 + soluna.netjs）
```

`make web-ext` 需要 emsdk / emcc 在 PATH；soluna 运行时产物默认在
`3rd/soluna/bin/emcc/release/{soluna.js,soluna.wasm}`。路径不同时用
`SOLUNA_RUNTIME_DIR=<目录>` 或 `SOLUNA_JS_PATH` + `SOLUNA_WASM_PATH` 覆盖。

side module 的输入是 `clibs/` 与 `make.lua`：比它们旧时 `prepare:runtime` 直接报错
（旧模块在浏览器里只报 `No preload extlua '…'`，看着像 Lua 写错）。`--dev` 挂的是工作区
这份 `bin/wasm/pvzmat.wasm`，过期或缺文件时 `tools/run_web.sh` 会用镜像的 side 阶段自动重编。

## 运行

```sh
pnpm install
pnpm dev          # 先 prepare:runtime，再起 vite
pnpm build        # 产出 dist/（SITE_BASE=/pvz/ 可指定子路径）
```

`prepare-runtime.mjs` 生成：

```
public/runtime/<哈希>/          soluna.js / wasm / worker，共用运行时版本
public/game/content/            版本化后的游戏文件，按文本和二进制分目录
public/game/manifest.json       分层清单 { mode, boot, tiers, urls, runtime }
public/loading/bg.webp          首屏加载页背景（来自 scenes/Day.webp）
public/manifest.json            PWA 主屏启动：fullscreen + landscape
public/_headers                 部署响应头
```

manifest 来自 `build/stream_plan.json`（`tools/atlas_plan.py`）。分层、门控与实测数字见
[docs/asset-streaming.md](../docs/asset-streaming.md)。`mode=all` 或没有 plan 时全部进 boot；
tier 里出现但站点没有的文件会直接报错。

## Docker（推荐）

本机没有 emcc / node 时用仓库根的镜像：

```sh
tools/run_web.sh                 # 构建 + 启动 → http://localhost:8090
tools/run_web.sh --detach        # 后台
tools/run_web.sh --no-build      # 跑现有镜像
tools/run_web.sh --dev           # 开发模式
```

重跑即「停旧的开新的」：同名容器与占着目标端口的本项目容器会先被删掉，端口稳定在
8090；被别的进程占用时报错并打印占用者。

镜像分六段，层缓存按输入生效：`toolchain`（emsdk + pillow/numpy/fonttools）、
`runtime`（只吃 `3rd/`）、`side`（`clibs/` → pvzmat.wasm）、`resources`（`assets/` +
`data/` + `tools/`）、`site`（`src/` + `gen/` + `build/` → vite）、`nginx`。
改一行 Lua 只重跑 site；改素材才重跑 resources；动 `3rd/` 才重编 wasm。

开发模式不重建镜像：站点壳（`index.html` + JS + wasm 运行时）从镜像解包到
`build/dev/html`，再把工作区的 `src/`、`gen/`、`build/atlas`、`build/audio`、
`build/fonts`、`main.game`、`assets/audio` 挂进容器。改完存盘刷浏览器；
`--watch` 在新增/删除文件时重算清单。清单由 `tools/web_root.py` 现场生成，
口径对齐 `prepare-runtime.mjs`。工作区文件走 ETag，缺少的产物从镜像中读取版本化 URL。
改站点壳本身要重建镜像。

## 移动端与超采样

- **自动横屏**（`src/mobile.ts`）：触屏设备第一次抬手就静默申请全屏 +
  `orientation.lock('landscape')`（Android Chrome 直接横屏铺满；失败下次抬手重试，最多 3 次）。
- **竖屏提示**：锁不住方向的平台（iOS Safari）只在顶部浮一条不拦输入的小提示
  （有全屏 API 才给「全屏横屏」按钮，可关掉）；`public/manifest.json`
  （prepare-runtime 生成）让主屏启动直接全屏横屏。
- **触摸输入**：sokol 只发 `touch_begin/moved/end` 且 `preventDefault`，
  由 `src/app.lua` 翻译成 `mouse_move` + `mouse_button`，场景只认鼠标。
- **视口与手势**：`viewport-fit=cover`、`100dvh`、`env(safe-area-inset-*)`；
  `touch-action: none`、`overscroll-behavior: none`、拦 `gesturestart`；
  底色与 `main.game` 的 `0x0a1a0a` 一致。
- **超采样**：`src/main.ts` 默认把 `devicePixelRatio` 抬到 ≥2（`?pvz_ss=1` 回退 1× 做对照，
  `?pvz_ss=N` 指定倍数、封顶 3），配合 `main.game` 的 `high_dpi : true` 把
  framebuffer 放大后由浏览器缩回，文字/精灵边缘受益。坐标空间保持上游语义
  （设计 → 逻辑像素）；圆角的平滑由片元 SDF 负责，不依赖超采样。
  原理见 [docs/issue-ui-antialias.md](../docs/issue-ui-antialias.md)。

排查：`?pvz_rotate=1` 在桌面强制显示横屏提示（看样式），`?pvz_rotate=0` 关掉提示。

## 静态托管与压缩

pthread 运行时要求页面 `crossOriginIsolated`：

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
Cross-Origin-Resource-Policy: same-origin
```

`docker/nginx.conf` 与 `website/_headers` 都已配置。GitHub Pages 不能设自定义响应头，
不能直接部署；Cloudflare / Netlify / Vercel 可以。

`.lua` / `.dl` 默认落 `application/octet-stream`，多数托管不压缩；
`_headers` 里把 `/game/content/text/` 标成 `text/plain`，nginx 对
`application/octet-stream` 与 `application/wasm` 启用 gzip。清单走 ETag，
带哈希的游戏和运行时文件走一年 `immutable`。
换托管后自检：

```sh
site=https://example.com/pvz
manifest="$(curl -fsS "$site/game/manifest.json")"
plants_url="$(printf '%s' "$manifest" | python3 -c 'import json,sys; print(json.load(sys.stdin)["urls"]["gen/data/plants.lua"])')"
runtime_url="$(printf '%s' "$manifest" | python3 -c 'import json,sys; print(json.load(sys.stdin)["runtime"])')"
curl -sI -H 'Accept-Encoding: gzip' "$site/game/$plants_url" | grep -Ei 'content-encoding|vary|cache-control'
curl -sI -H 'Accept-Encoding: gzip' "$site/${runtime_url}soluna.wasm" | grep -Ei 'content-encoding|cache-control'
```

## 部署（Cloudflare Workers）

`wrangler.jsonc` 只声明 Worker 托管 `./website/dist`（`assets.directory`），
缺文件返回 404 而不是回 `index.html`。

一次性准备：拿 Account ID；创建只含 **Account → Workers Scripts → Edit** 的 API Token；
仓库 Secrets 配 `CLOUDFLARE_API_TOKEN`、`CLOUDFLARE_ACCOUNT_ID`。不要打开 Workers
Builds 的 Git 自动构建：它的构建机没有 emcc/Pillow/fonttools。

`.github/workflows/deploy-workers.yml`：push `main`（纯文档改动不触发）或手动运行 →
checkout（含子模块）→ docker build（gha 缓存）→ 取 `/usr/share/nginx/html` 到
`website/dist` → `wrangler deploy` → 自检 COOP/COEP 与压缩。

本机发布：

```sh
npx wrangler@4 login
make deploy
```

部署后自检：

```sh
curl -sI "$site/" | grep -i 'cross-origin'
curl -sI -H 'Accept-Encoding: br, gzip' "$site/game/$plants_url" | grep -i content-encoding
curl -sI "$site/nope" | head -1      # 应该 404
```

| 现象 | 原因 |
| --- | --- |
| 白屏、`SharedArrayBuffer is not defined` | 缺 COOP/COEP，`_headers` 没进 dist 根目录 |
| `plants.lua` 没有 `content-encoding` | 被当 octet-stream，`Content-Type: text/plain` 没生效 |
| 旧标签页在部署后加载资源时收到 404 | 刷新标签页，获取本次部署的资源清单 |

自定义域名在 Workers → Settings → Domains & Routes 绑定。想用 Pages 也行：
`npx wrangler pages deploy website/dist --project-name pvz-online`。

## 已知缺口

- wasm 后端是 sokol + emdawnwebgpu，只有 WebGPU，没有 WebGL 回退；无 GPU 的
  无头环境会白屏，实机要在带 GPU 的桌面浏览器看。
- emcc 版本与胶水补丁绑定（当前 4.0.17）；换版本需按 `tools/patch_wasm_glue.sh`
  的残留检查调整。
- 音频在后台层，进游戏后几秒才可能有 BGM；`src/audio/audio.lua` 会重试。
