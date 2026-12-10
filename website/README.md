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

## 运行

```sh
pnpm install
pnpm dev          # 先 prepare:runtime，再起 vite
pnpm build        # 产出 dist/（SITE_BASE=/pvz/ 可指定子路径）
```

`prepare-runtime.mjs` 会生成：

```
public/runtime/soluna.js|wasm   运行时
public/game/**                  main.game + src + gen + build/{atlas,audio,parts} + assets/fonts
public/game/manifest.json       文件清单，浏览器按清单 fetch 后写进 MEMFS
```

## 目录

| 文件 | 作用 |
| --- | --- |
| `scripts/prepare-runtime.mjs` | 拷运行时、拷游戏文件、生成清单 |
| `src/runtime.ts` | `createApp` 工厂加载 + `preRun` 写 MEMFS |
| `src/main.ts` | 拉清单、上报加载进度、启动 `main.game` |

## 已知缺口（本目录是脚手架，尚未在 CI 跑通）

- **网络桥未接线**：wasm 构建需要
  `--js-library clibs/netjs/soluna_ws.js --js-library clibs/netjs/soluna_http.js`，
  并把 `clibs/netjs/soluna_netjs.c` 编进主模块（或按 `-DSOLUNA_NETJS_EXTLUA`
  编成 extlua 侧模块）。没接线时 `soluna.netjs` 不可用，Web 端网络层会降级
  （`socket.available()` 为 false 走 JS 桥，但桥本身缺失）。
- **extlua 侧模块**：`main.game` 的 `extlua_preload : sample`（骨骼镜像材质）在 wasm 下
  需要 extlua 侧模块支持，当前 native 的 `build/lib/sample.*` 不能直接用。
- **pthread**：soluna 的 Web 构建使用 `-pthread`，部署需要 COOP/COEP 响应头
  （`Cross-Origin-Opener-Policy: same-origin`、`Cross-Origin-Embedder-Policy: require-corp`）。
- 本机没有 emcc 产物，以上流程未在此环境验证过；接 CI 时再补齐。
