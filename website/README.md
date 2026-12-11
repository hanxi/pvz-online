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
public/game/**                  main.game + src + gen + 3rd/jsonlua + build/{atlas,audio,parts} + assets/fonts
public/game/manifest.json       文件清单，浏览器按清单 fetch 后写进 MEMFS
```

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

镜像分三段：`emscripten/emsdk:4.0.17` 生成配表/图集/骨骼并编 wasm（命令与
`3rd/soluna/.github/actions/soluna` 一致，含 `tools/patch_wasm_glue.sh` 对 emcc 4.x
WebGPU 胶水的修复）→ `node:22` 跑 `prepare:runtime` + `vite build` → `nginx` 托管
`dist/` 并补上 pthread 需要的 COOP/COEP 头（配置在 `docker/nginx.conf`）。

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
