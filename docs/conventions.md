# 工程规范

本文是 `pvz/` 的工程约定。代码与本文冲突时，先改其中一边，不要留两套说法。

## 1. 定位与运行模型

- soluna（Sokol + ltask）单线程渲染循环，Lua 5.4。所有 IO 必须是**非阻塞 + 每帧推
  进**，禁止在 `update(dt)` 里等待网络、文件或锁。
- 逻辑走固定 60Hz 步长；`src/core`、`src/data`、`src/battle`、`src/modes` 不 `require
  "soluna"`，保证能用系统 Lua 无头跑测试。
- 目标平台 macOS / Linux / Windows；Web（wasm）是可选目标，只做站点壳
  （`website/`），不参与编译。

## 2. 目录与边界

| 目录 | 放什么 | 不放什么 |
| --- | --- | --- |
| `src/` | 运行时 Lua（场景、逻辑、渲染、UI、网络协议层） | C / JS、生成物 |
| `clibs/` | 我们自己的 C 模块与包装：`tls`、`lsocket`、`netjs` | 上游源码、Lua |
| `3rd/` | vendored 上游（submodule）：soluna / lsocket / mbedtls / jsonlua | 我们写的代码 |
| `patches/` | 对上游的本地补丁 + 说明 | 成品代码 |
| `website/` | wasm 站点壳（加载预构建运行时） | 引擎/游戏源码 |
| `assets/` | 源素材快照（立绘、音频、字体、CA） | 生成物 |
| `data/` | 配表快照（JSON，来自客户端提取） | 运行时 Lua |
| `gen/`、`build/` | 管线生成物，**不入库** | 手写文件 |
| `tools/` | Python / Shell 开发脚本与测试服务器 | 运行时依赖 |
| `tests/` | 测试与夹具 | 业务代码 |
| `docs/` | 约束、网络、issue 记录 | 临时笔记 |

依赖方向（单向，禁止回指）：

```
core ← data ← battle ← modes ← scenes ← app
net 独立；view / ui 依赖 core 与 soluna
```

## 3. Lua 规范

- 缩进**制表符**，与现有文件保持一致；UTF-8，无 BOM。
- 模块返回一张表；私有函数用 `local`；常量用 `local NAME`。
- 对象用 `M.new(...)` + `setmetatable`；每帧入口统一叫 `update(dt)`。
- 错误返回 `nil, err`，不 `error()`（只有初始化期不可恢复的错误才抛）。
- 注释写「为什么」；中文，密度对齐相邻代码，不做逐行翻译。
- 禁止全局变量；`require` 一律从工程根写：`require "src.net.socket"`。
- 避免每帧分配大表、拼接长字符串（`s = s .. x` 循环是 O(n²)）；用 buffer 表 +
  `table.concat`。
- 时间、随机、外部 IO 要可注入（如 `http.new{ now = ... }`），否则无法测。

## 4. C 模块规范（`clibs/`）

- 一个模块一个目录：实现 + `*_extlua.c` 包装 + 需要时附 README。
- extlua 包装导出 `extlua_init`，调 `luaapi_init()`，注册 `soluna.<module>`；不要依赖
  引擎导出 `lua_*` 符号。
- 内存所有权：谁分配谁释放；跨 Lua 边界的字符串一律拷贝。JS 桥返回的指针约定为
  `_malloc` 分配、由 C 侧 `free`。
- userdata 同时实现 `__gc` 与 `__close`（Lua 5.4 to-be-closed）。
- 所有读缓冲、队列、消息体必须有上限（参考网络层：outbox 256 KB、`max_body` 32 MB）。
- 错误要分类（`network` / `tls_protocol` / `tls_verify` / `tls_config` / `protocol`），
  不可重试的错误必须让上层能识别。
- C 层不阻塞、不睡眠、不回调业务 Lua（除明确约定的 `close`）。

## 5. 网络层契约

- 统一 transport 四个方法：`status` / `recv` / `try_send` / `close`，外加
  `error` / `error_kind`；TLS 和明文实现同一契约，协议层不感知。
- 协议层每帧 `update`，禁止等待；连接池、重试、重定向、超时都在 Lua 层。
- 安全默认：TLS 强校验 + 内置 CA；`insecure` 必须双开关；请求头拒绝控制字符与托管
  头；响应拒绝冲突 `Content-Length` 与意外 101；`https → http` 不跟随。
- 新增协议行为必须同时补 `tests/net/*.lua`、`tests/ws.lua` 或 `tests/web/*` 用例。

## 6. 资源与生成链

- `main.game` 是 datalist（`key : value`），值里不能有未加引号的空格。
- `.dl` 清单由 `tools/pack_atlas.py`、`pack_audio.py`、`export_rig.py` 生成，**不手改**。
- 图片只支持 PNG（引擎只编了 STBI PNG 解码）；音频用 ogg。
- 素材/配表改动走 `tools/` 脚本，保持 `docs/apk-manifest.json`（客户端素材路径台账）与 `data/SOURCE.json` 可追溯。

## 7. 测试

| 命令 | 覆盖 |
| --- | --- |
| `make test` | 纯 Lua 逻辑 + JSON，无 IO |
| `make test-http` | URL/报文纯函数 + 本地 echo server 集成 |
| `make test-ws` | RFC6455：分片、控制帧、大包、背压、心跳 |
| `make test-tls` | 自签 CA：https/wss、证书失败、降级拦截 |
| `make test-hub` | 调试 hub 的 HTTP 端点与 WS 链路 |
| `make test-web` | Web 桥：Node 跑 JS 库 + 假 netjs 跑 Lua 适配层 |
| `make autotest` | 后台启动游戏，读 `[STATE]` 断言整关（`ARGS="--stage 1034"` 指定关卡） |
| `make test-match` | 联机帧同步：房间服协议 + 双 Lua 客户端真对打 |
| `make verify` | 交付前的一键门禁（`test` + 各 audit + `test-match`） |

- 新行为先写用例；修 bug 时用例要能复现原问题。
- 测试服务器统一放 `tools/`（`http_echo_server.py`、`ws_echo_server.py`、`debug_hub.py`）。
- 提交前至少跑与改动相关的那一组；改网络/渲染必须全量。

## 8. 确定性四条（帧同步 / 回放的前提）

`src/battle/` 里任何一次改动都要能通过这四条，否则联机与回放会跑偏：

1. **步长固定**：只允许整帧推进（`World:tick(dt)` 的 `dt` 由调用方统一给 1/60 或 1/30），
   禁止在逻辑层读真实时钟、帧率、`os.time()`、`math.random()`。
2. **随机只看关卡 seed**：所有随机走 `World.rng`（`level.seed` 驱动）；要新随机源就加到 `World` 上，
   不能用全局 `math.random`。
3. **遍历顺序固定**：世界状态用数组（`plants/zombies/projectiles/suns`）按 `ipairs` 顺序处理；
   需要哈希/比对时也按同一序，不遍历 `pairs` 的哈希表。
4. **只经由命令改世界**：玩家输入一律 `Host:submit(cmd)` → `lockstep` → `Host.apply_cmd`；
   直接在场景里改 `world` 会绕开录制与两端对齐（仅 `PVZ_LEGACY_BATTLE=1` 排查用）。

取证方式：`tests/host.lua`（同 seed 同命令 → 同哈希、卡帧、回放）与
`tests/match/lua_dual.lua`（真 WS 双开 300 帧比对），两条都在 `make test` / `make test-match` 里。

## 9. 文档

- `docs/` 一题一文：约束（engine-notes）、网络（network）、问题复盘（issue-*）。
- 决策记录写清结论、理由、放弃的方案，以及适用/失效条件。
- 路径、命令、协议变更必须同一次提交内更新文档，不留过期描述。

## 10. Git

- 分支 `main`；提交信息 `type(scope): 中文摘要`，type 取 `feat|fix|refactor|test|docs|chore`。
- 生成物与本地产物不入库：`gen/`、`build/`、`.shots/`、`website/public/{game,runtime}`。
- submodule **只改指针，不改内容**。需要改上游行为 → 写进 `patches/<module>/`，并在
  构建入口加一步幂等打补丁；上游合入后删补丁（当前 `patches/` 为空：引擎 pin 已含 #127 修复）。
- 大二进制素材（`assets/`）单独提交，便于回滚与 diff 隔离。
- 不提交私钥、token、`.env`；只提交公开的 CA bundle。

## 11. 已知例外（有意为之）

- DNS 解析在 `lsocket.connect` 内同步（纯 IP 走 `AI_NUMERICHOST` 不解析）；正式联网
  前需预解析或换异步方案。
- Web 端没有原生 TCP：HTTP/WS 走浏览器消息桥，协议实现分叉为 `webws` / `webhttp`。
- TLS 不做 OCSP/CRL，也不做 SPKI pinning；证书吊销不在范围内。
- wasm 构建接线未完成（见 `website/README.md`），本机无 emcc 产物。
