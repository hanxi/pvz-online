# website

soluna wasm 的浏览器外壳。形态对齐 [cloudwu/deepfuture](https://github.com/cloudwu/deepfuture)
的 `website/`：站点只负责加载**预构建**的 wasm 运行时和游戏文件，不参与 C/Lua 编译。

## 前置

1. 生成游戏数据（`gen/`、`build/` 是 gitignore 的生成物）：

   ```sh
   make data assets rigs
   ```

2. 用 emcc 构建 soluna，产物默认在
   `3rd/soluna/bin/emcc/release/{soluna.js,soluna.wasm}`；
   路径不同时用环境变量覆盖：

   ```sh
   SOLUNA_JS_PATH=/path/to/soluna.js SOLUNA_WASM_PATH=/path/to/soluna.wasm pnpm run prepare:runtime
   ```

3. 构建 extlua side module（骨骼镜像材质 + 浏览器网络桥）：

   ```sh
   make web-ext       # 产物 bin/wasm/pvzmat.wasm
   ```

   `prepare-runtime` 会把它打进游戏清单的 `bin/wasm/`，启动参数
   `cpath=/bin/wasm/?.wasm` 供 `main.game` 的 `extlua_preload : pvzmat` 加载。

## 运行

```sh
pnpm install
pnpm dev          # 先 prepare:runtime，再起 vite
pnpm build        # 产出 dist/（SITE_BASE=/pvz/ 可指定子路径）
```

`prepare-runtime.mjs` 会生成：

```
public/runtime/soluna.js|wasm   运行时（pthread 版还有 soluna.worker.js）
public/game/**                  main.game + src + gen + 3rd/jsonlua + build/{atlas,audio,parts,fonts} + assets/audio
public/game/manifest.json       分层清单：{ mode: "stream"|"all", boot: [...], tiers: [{ name, initial, files }] }
public/loading/bg.webp         首屏加载页背景图（从 assets/backgrounds/client/scenes/Day.webp 拷来）
```

`manifest.json` 的分层来自仓库根的 `build/stream_plan.json`（`tools/atlas_plan.py` 产出）：

- `mode`：`stream` 才分层；`all`（或没有 plan）时全部算 `boot`，行为与以前一致；
- `boot`：启动前必须到位的文件（`main.game`、`src`、`gen/data`、`gen/rigs.lua`、`gen/fonts.lua`、
  首屏字体、`build/audio`、`pvzmat.wasm`；UI 已自绘，没有 `ui` 图集；
  **音频不在 boot 里**，见下一条）。`index.html` 用 `<link rel=preload as=fetch>` 让字体与
  `gen/data/plants.lua` 不等清单就先起跑（`main.ts` 的 fetch 用 `credentials:'omit'` 与之对齐，
  否则不会复用）；
- `tiers`：启动后由 `main.ts` 的后台 `pump()` 按顺序并发拉取（并发 6、失败重 2 次），
  每个文件到了就写进 MEMFS；Lua 侧靠「文件在不在」判断就绪（`src/boot/assets.lua`）。
  逐实体的 `gen/rigs/<Key>.lua` 不进站点，运行时用 `gen/rigs/tier_*.lua`（一层一个表）；
  `initial` 是手机小包的预置标记（`make assets INITIAL_LEVELS=N`），Web 不区分。
- 音频两层（BGM 一共十几 MB，等它就是等黑屏）：`audio` = 菜单曲 + 全部音效（插在 `cards`
  之后）、`audio_bgm` = 其余 BGM（排最后一层）。曲子比场景晚到时由
  `src/audio/audio.lua` 的 `M.tick` 重试接上。

首屏在 soluna 起来之前是浏览器的一块空画布，所以 `index.html` 里有一块 `#loading`
（游戏背景 + 奶油圆角卡 + 胶囊进度条 + 贴士轮播），`startSoluna` 返回后淡出并从 DOM 摘掉；
样式在 `src/style.css`，文案/进度在 `src/main.ts`。

没有 `build/stream_plan.json`（没跑 `make assets`）时退回单层：全部文件算 `boot`，行为与以前一致。
运行时开关从 query string 进 `Module.ENV`：`?pvz_stream=0`（回退全量）、
`?pvz_atlas_trace=1`（看每包 ensure 耗时）等。
口径与实测数字见 [`docs/asset-streaming.md`](../docs/asset-streaming.md)。

运行时来源两种写法：`SOLUNA_RUNTIME_DIR=<目录>` 整目录拷（默认推荐，worker 不会漏），
或 `SOLUNA_JS_PATH` + `SOLUNA_WASM_PATH` 只拷两个文件。

## Docker（推荐）

本机没有 emcc / node 时用镜像一次跑通（仓库根目录的 `Dockerfile`）：

```sh
git submodule update --init --recursive   # 构建上下文要带 3rd/，镜像里不联网 clone
tools/run_web.sh                          # 构建 + 启动 → http://localhost:8090（Ctrl+C 停止）
```

常用变体：`--detach` 后台运行，`--no-build` 直接跑现有镜像，`--port 8080` 换端口
（默认 8090 被占用时会自动顺延）；等价于 `make web WEB_ARGS="--detach"`。底层就是 `docker build` + `docker run`。

国内访问 Docker Hub 被墙时走加速站（脚本默认就是 `docker1.hanxi.cc`），pip / npm 源也能覆盖；
海外想直连 docker.io 用 `tools/run_web.sh --dockerhub docker.io`。

镜像分五段（`Dockerfile` 里按「改什么才重编什么」切分，docker 层缓存跟着生效）：
`toolchain`（`emscripten/emsdk:4.0.17` + python/pillow/numpy 等）分叉出四条支线：
`runtime` 只吃 `3rd/`，native + emcc 编 soluna（命令与
`3rd/soluna/.github/actions/soluna` 一致，含 `tools/patch_wasm_glue.sh` 对 emcc 4.x
WebGPU 胶水的修复）；`side` 只吃 `clibs/` + `make.lua`，编 `pvzmat.wasm`；`resources`
只吃 `assets/` + `data/` + `tools/`，生成配表/图集/音频/骨骼；`site` 吃 `src/` + `gen/` +
`build/`，跑 `prepare:runtime` + `vite build`；最后 `nginx` 托管 `dist/` 并补上 pthread
需要的 COOP/COEP 头（配置在 `docker/nginx.conf`）。

层缓存已热时的实测：改一行 Lua 重建 5s（只重跑 `site`）；改素材/配表约 25s（重跑
`resources`，与 wasm 阶段并行；图集打包按包并行，`ATLAS_JOBS=N` 可限核）；只有动 `3rd/`
才重编 wasm（约 45s）。

### 开发模式（`--dev`）

```sh
tools/run_web.sh --dev              # = make web-dev
tools/run_web.sh --dev --watch      # 新增/删除文件时自动重算清单
```

不重建镜像：站点壳（`index.html` + JS + wasm 运行时）从镜像解包一次到 `build/dev/html`，
再把工作区的 `src/`、`gen/`、`build/atlas`、`build/audio`、`build/fonts`、`main.game`、`assets/audio`
挂进容器（缺的条目用镜像里那份兑底，比如尚未 `make web-ext` 时的 `pvzmat.wasm`）。
改完存盘刷浏览器即可，重启整套约 0.4s。

清单由 `tools/web_root.py` 现场生成，口径对齐本目录的 `prepare-runtime.mjs`
（`GAME_ENTRIES` / `skipFile` / 分层 manifest）——改一边记得改另一边。
站点壳自身（`src/*.ts`、`index.html`）不走这条路：改了壳要正常构建一次镜像。

`main.game` 的 `extlua_preload : pvzmat` 在浏览器里由 `bin/wasm/pvzmat.wasm` 满足：
该 side module 的 `extlua_init` 同时注册 `ext.material.perspective_quad`（骨骼镜像/
非均匀缩放）与 `soluna.netjs`（WebSocket / fetch 桥）。`clibs/netjs` 的实现走
`EM_JS` + `proxyToMainThread` + C 侧原子队列，不依赖 `--js-library`，主模块不用额外接线。

## 目录

| 文件 | 作用 |
| --- | --- |
| `scripts/prepare-runtime.mjs` | 拷运行时、拷游戏文件、生成清单 |
| `src/runtime.ts` | `createApp` 工厂加载 + `preRun` 写 MEMFS |
| `src/main.ts` | 拉清单、上报加载进度、启动 `main.game` |

## 静态托管与压缩

两个硬前提：**能设响应头**、**会压缩**。

- 头：`Cross-Origin-Opener-Policy: same-origin` + `Cross-Origin-Embedder-Policy: require-corp`
  （再加 `Cross-Origin-Resource-Policy: same-origin`）。缺了 `crossOriginIsolated` 就是 false，
  `SharedArrayBuffer` 不可用，pthread 版运行时直接起不来。
  **GitHub Pages 不能设自定义响应头**，所以本作目前不能直接部署到 Pages；硬上只能用
  `coi-serviceworker` 这类用 Service Worker 注入头的做法，它与 pthread 子资源、缓存策略的
  交互很脆弱，不建议。Cloudflare Pages / Netlify 用 `_headers`，Vercel 用 `vercel.json` 都能配：

  ```
  /*
    Cross-Origin-Opener-Policy: same-origin
    Cross-Origin-Embedder-Policy: require-corp
    Cross-Origin-Resource-Policy: same-origin
  ```

- 压缩：托管方按 **MIME** 决定压不压。本项目的 `.lua`/`.dl` 会落成
  `application/octet-stream`，`runtime/*.wasm` 是 `application/wasm`——这两类在多数静态托管上
  **默认不压**，首屏 3.4MB 与运行时 2.1MB 就是明文传输。`docker/nginx.conf` 已把两类都列进
  `gzip_types` 并开了 `gzip_vary`（实测 `soluna.wasm` 1.42MB → 528KB、首屏 64 个文件
  3.43MB → 0.88MB）。换托管后先自检（两条都要出现 `content-encoding: gzip`）：

  ```sh
  site=https://example.com/pvz
  curl -sI -H 'Accept-Encoding: gzip' "$site/game/gen/data/stage_units.lua" | grep -i 'content-encoding\|vary'
  curl -sI -H 'Accept-Encoding: gzip' "$site/runtime/soluna.wasm" | grep -i 'content-encoding'
  ```

## 部署（Cloudflare Workers 静态资源）

站点是纯静态的，但**构建**需要 emcc + python + node（见「前置」），所以构建放在 Docker 里
（本机或 GitHub Actions），再用 `wrangler deploy` 发布。仓库根的 `wrangler.jsonc` 只声明
一件事：Worker 没有脚本，只托管 `./website/dist`（`assets.directory`），缺文件返回 404
而不是回 `index.html`。

### 一次性准备

1. Cloudflare 控制台右侧拿 **Account ID**。
2. My Profile → API Tokens → Create Token，权限只勾 **Account → Workers Scripts → Edit**
   （不建议给 Pages 或全局 Key）；顺手设个过期时间，泄露可随时吊销。
3. 仓库 Settings → Secrets and variables → Actions 添加 `CLOUDFLARE_API_TOKEN`、
   `CLOUDFLARE_ACCOUNT_ID`。
4. 已经连了 Workers Builds 的 Git 构建的话，去 Workers → 项目 → Settings → Builds 断开：
   它的构建机没有 emcc/emsdk、Pillow/fonttools，而 `gen/`、`build/`、`soluna.wasm` 都是
   生成物，那条链路每次 push 都会失败。

### 自动部署

`.github/workflows/deploy-workers.yml`：push 到 `main`（纯文档改动不触发）或手动
Actions → deploy-workers → Run workflow：

```
checkout（含 3rd 子模块）→ docker build（gha 层缓存）→ 取 /usr/share/nginx/html
→ website/dist → wrangler deploy → 自检 COOP/COEP 与压缩
```

- Worker 名来自 `wrangler.jsonc` 的 `name`（当前 `pvz-online`），地址是
  `https://pvz-online.<你的子域>.workers.dev`；
- 没有 Worker 脚本，所有请求都走静态资源——免费额度下请求不计量、不占 CPU；
- `website/dist` 实测 109MB / 171 个文件（静态资源限制：单文件 25MiB、总数 20000）；
- 自检失败会让 Action 直接发红：COOP/COEP 缺失就意味着线上白屏。

### 本机发布（可选，不用 CI 的 token）

```sh
npx wrangler@4 login     # 浏览器 OAuth，token 只落本机，可 logout
make deploy              # docker build → website/dist → wrangler deploy
```

### 部署后自检

```sh
site=https://pvz-online.<子域>.workers.dev
curl -sI "$site/" | grep -i 'cross-origin'          # 必须有 COOP/COEP，否则白屏
curl -sI -H 'Accept-Encoding: br, gzip' "$site/game/gen/data/plants.lua" | grep -i content-encoding
curl -sI "$site/nope" | head -1                     # 应该 404（not_found_handling = none）
```

常见故障：

| 现象 | 原因 |
| --- | --- |
| 白屏、控制台 `SharedArrayBuffer is not defined` | 缺 COOP/COEP：`_headers` 没进 `website/dist/` 根目录 |
| 首屏明显变慢、`plants.lua` 没有 `content-encoding` | `.lua` 被当 octet-stream，`_headers` 里的 `Content-Type: text/plain` 没生效 |
| 改了素材但页面还是旧的 | 资源名不带哈希：`/game/*` 是 `max-age=0, must-revalidate`，代理忽略时可破一次 `?v=` |

自定义域名：Workers → 项目 → Settings → Domains & Routes 绑定，证书自动。

想用 Pages 也行，同一份产物换个命令即可（`_headers` 同样生效）：
`npx wrangler pages deploy website/dist --project-name pvz-online`。

## 已知缺口

- **pthread**：soluna 的 Web 构建使用 `-pthread`，部署需要 COOP/COEP 响应头
  （`Cross-Origin-Opener-Policy: same-origin`、`Cross-Origin-Embedder-Policy: require-corp`）。
  `docker/nginx.conf` 已经带上；换成其它静态服务器时要照抄，否则运行时起线程失败。
  vite dev 默认没有这两个头，本地手测需要在 `vite.config.ts` 的 `server.headers` 里补上。
- **WebGPU**：soluna 的 wasm 后端是 sokol + emdawnwebgpu，只有 WebGPU 一条路，没有 WebGL 回退。
  无 GPU 的容器/无头浏览器里 `requestDevice` 后设备会立刻被销毁（日志 `sapp:92 Device was destroyed`），
  页面白屏；实际画面要在带 GPU 的桌面浏览器里看。已验证到的程度：资源清单拉完、Lua 侧 9 个
  服务全部 startup、side module（材质 + netjs）加载成功、无 Lua 报错。
- **emcc 版本**：wasm 胶水的 `setBindGroup` 修复与 emcc 4.0.17 绑定，换版本后
  `tools/patch_wasm_glue.sh` 的残留检查会在构建期报错，需要按新 glue 调整。
