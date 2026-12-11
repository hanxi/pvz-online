# 工程规范

代码与本文冲突时，先改其中一边，不要留两套说法。

## 1. 运行模型

- soluna（Sokol + ltask）单线程渲染循环，Lua 5.5。所有 IO 必须**非阻塞 + 每帧推进**，
  禁止在 `update(dt)` 里等待网络、文件或锁。
- 逻辑固定 60Hz；`src/core`、`src/data`、`src/battle`、`src/modes` 不 `require "soluna"`，
  保证能用 soluna 自带 Lua（`make host-lua`）无头测试。
- 目标平台 macOS / Linux / Windows；Web（wasm）由 `website/` 站点壳加载预构建运行时。

## 2. 目录与依赖

| 目录 | 放什么 | 不放什么 |
| --- | --- | --- |
| `src/` | 运行时 Lua（场景、逻辑、渲染、UI、网络） | C/JS、生成物 |
| `clibs/` | 自有 C 模块：`tls`、`lsocket`、`netjs`、`pvzmat` | 上游源码、Lua |
| `3rd/` | submodule：soluna / lsocket / mbedtls / jsonlua | 我们写的代码 |
| `patches/` | 对上游的本地补丁 + 说明 | 成品代码 |
| `website/` | wasm 站点壳 | 引擎/游戏源码 |
| `assets/` `data/` | 闭包素材与配表快照 | 生成物 |
| `gen/` `build/` | 管线生成物（不入库） | 手写文件 |
| `tools/` `tests/` `docs/` | 脚本、测试、文档 | 运行时依赖 |

依赖方向单向：`core ← data ← battle ← modes ← scenes ← app`；
`net` 独立，`view` / `ui` 依赖 `core` 与 soluna。

## 3. Lua

- **制表符缩进**，UTF-8 无 BOM；模块返回表，私有函数 `local`。
- 对象用 `M.new(...)` + `setmetatable`；每帧入口叫 `update(dt)`。
- 错误返回 `nil, err`，不随意 `error()`；不可恢复的初始化错误才抛。
- 注释写「为什么」，中文，密度对齐相邻代码。
- 禁止全局变量；`require` 从工程根写：`require "src.net.socket"`。
- 避免每帧分配大表或循环拼字符串；用 buffer 表 + `table.concat`。
- 时间、随机、外部 IO 要可注入（如 `http.new{ now = ... }`），否则无法测。

### UI / 文案 / 字体

- 固定文案走 `src/ui/i18n.lua` 的 `i18n.t`，中英同时改；植物/僵尸名用 `i18n.unit_name`，
  关卡名用 `i18n.level_name`。
- 字体先找系统字体（`config.font.families`，zh/en 同一组 CJK 候选），再回退
  `build/fonts/NotoSansSC-Regular.ttf`；不要写死某个 ttf 路径。切语言后必须
  `text.init(fonts.load(lang))` 并清 label 缓存。
- 文案只用 Noto Sans SC 覆盖的字符：不要 emoji、`⌊⌋` 等技术符号；取整公式用 `[]`，
  删除 `U+200E` 等不可见控制符，否则 `make font` 报缺字。
- 改完文案必须重跑 `make font`：`build/fonts` 是构建期的字符子集，不会自己跟着变。
  门禁 `make audit-font`（`tools/subset_font.py --check`）比对产物 cmap 与当前文案，
  缺字会打印来源文件；线上表现是「新加的那个字变方框」，其余字正常。
- 字库文件不带内容哈希，缓存只能走 ETag 协商：`website/_headers` 里不要把
  `/game/build/fonts/*` 放进长缓存组（否则升级后浏览器继续用旧子集）。
- UI 独立自绘：菜单/选关/设置/HUD/进度条统一走 `src/ui/theme.lua`
  （PvZ 2009「草坪台账」：亮绿底 + 奶油/薄荷纸卡 + 青柠主色 + 深棕描边与硬投影）。
  不引用客户端 UI 切片。
- 静态 quad 在 `enter`/构造期建一次，禁止在 `frame` 里 `quad.quad(...)`；
  圆角横条按设备比例懒建。新增自绘 quad 同步 `tools/manifest/visual_baseline.txt`。
- 圆角/胶囊用 `theme.chunk` / `pill` / `frame` / `card` / `bar`，不要在控件里自己拼 quad。
  默认路径是 extlua 材质里的**片元 SDF**（`clibs/pvzmat` 的 `rrect`）：一个形状 = 1 个 quad，
  半径/描边换算成整设备像素，覆盖率在片元里解析算，边缘与屏幕缩放无关
  （`PVZ_UI_SDF=0` 或没编 pvzmat 时退回下面的横条路径）。
- 回退路径（单测 / 没编 pvzmat / `PVZ_UI_SDF=0`）按**整像素**（当前坐标空间）切横条：
  相邻 band 共用 y 边，在抵消缩放的 layer（`K = 1.0001 / S`）里画；`ROWS_PER_DESIGN_PX = 4`，
  不要调小（行数低于 DPR 时台阶会成倍变粗）。两条路径的尺寸口径一致（都乘同一个 S），
  都只在换比例时重建一次。
- 回退路径的圆弧左右沿不取整：整像素部分一条 quad，不足一像素的两头补 1px、
  alpha 按覆盖率打折的边条；边条只在构造期建，行内 quad 不重叠。
- 超采样：`main.game` 写 `high_dpi : true`（soluna 原生设置，不需要补丁），站点壳
  再把 devicePixelRatio 抬到 ≥2（`?pvz_ss=1` 回退对照）。坐标空间保持上游语义
  （设计 → 逻辑像素）：因为圆角是解析覆盖、不被像素量化，所以不需要把
  `get_app_info` / `render_target_swapchain` / `get_xy` 换成 framebuffer 像素；
  换了反而把输入/resize 绑死在 sokol 的 dpi 语义上。
  **不要**改回 `sample_count = 4`：MSAA 对整数像素边界的横条无效。
- 外部材质的 `bindings` 只存裸句柄（不持 Lua 引用）：材质工厂里新建的 view / image
  必须挂到工厂返回的 table 上（如 `keepalive = { ... }`），否则 Lua GC 一跑
  `sg_destroy_view` 就把句柄销毁，整批绘制静默消失（菜单开屏几秒后圆角全没，
  战斗里因为每帧重写纹理槽才看不出）。
- 描边容器用同一个形状（`round_rect` 的 `opts.rim`），描边与填充共用 band 网格；
  描边厚度先四舍五入成**整设备像素** `rim_px = round(rim * S)`，上下共用同一个值，
  内圈窗口是 `[rim_px, H - rim_px]`。不要按设计坐标分别判上下：`rim*S` 带小数时一侧
  会多占一行，底部描边就比顶部细一档（胶囊看着「底边不对」）。
- 不要在形状内部加白色/浅色高光条；立体感用描边 + 硬投影 + 颜色档位。
- 调色板按 WCAG 2.1：正文 ≥4.5:1、非文字元件 ≥3:1；状态不能只靠色相，
  走亮暗（反底/描边）。进度条轨道用 `header`，不要用 `mint_hi` / `cream` / `mint_lo`。

## 4. C 模块（`clibs/`）

- 一个模块一个目录：实现 + `*_extlua.c` 包装 + 需要时附 README。
- extlua 包装导出 `extlua_init`，调 `luaapi_init()`，注册 `soluna.<module>`；
  不依赖引擎导出 `lua_*` 符号。
- 内存谁分配谁释放；跨 Lua 边界的字符串一律拷贝；JS 桥返回的指针由 C 侧 `free`。
- userdata 同时实现 `__gc` 与 `__close`。
- 读缓冲、队列、消息体必须有上限（网络层：outbox 256KB、`max_body` 32MB）。
- 错误分类（`network` / `tls_protocol` / `tls_verify` / `tls_config` / `protocol`），
  不可重试的错误要让上层能识别。
- C 层不阻塞、不睡眠、不回调业务 Lua（除约定的 `close`）。

## 5. 网络契约

- 统一 transport：`status` / `recv` / `try_send` / `close`，外加
  `error` / `error_kind`；TLS 与明文同契约，协议层不感知。
- 协议层每帧 `update`，禁止等待；连接池、重试、重定向、超时都在 Lua 层。
- 安全默认：TLS 强校验 + 内置 CA；`insecure` 必须双开关；拒绝托管请求头；
  拒绝冲突 `Content-Length`；`https → http` 不跟随。
- 新增协议行为必须同时补 `tests/net/*.lua`、`tests/ws.lua` 或 `tests/net/web.lua`。

## 6. 资源与生成链

- `main.game` 是 datalist（`key : value`），值里不能有未加引号的空格。
- `.dl` 清单由 `tools/pack_atlas.py`、`pack_audio.py`、`export_rig.py` 生成，不手改。
- 图片只支持 PNG；音频用 ogg，上游 soluna ≥ `e4a9430` 已编入 stb_vorbis
  （格式矩阵见 `docs/engine-notes.md`）。
- 构建顺序：`make data assets` → `make rigs`。`export_rig` 读
  `build/atlas/entity_bundles.json` 决定包名，顺序反了 `gen/rigs.lua` 会是旧包名。
- 素材/配表改动走 `tools/` 脚本；保持 `docs/apk-manifest.json` 与 `data/SOURCE.json` 可追溯。

## 7. 测试

| 命令 | 覆盖 |
| --- | --- |
| `make test` | 纯 Lua 逻辑 + JSON，无 IO（内容、IZ 构建、帧同步、UI、音频） |
| `make host-lua` | 编 `build/bin/lua`（soluna 自带 5.5，供所有宿主测试） |
| `make test-http` | URL/报文纯函数 + 本地 echo server |
| `make test-ws` | RFC6455：分片、控制帧、大包、背压、心跳 |
| `make test-tls` | 自签 CA：https/wss、证书失败、降级拦截 |
| `make test-hub` | 调试 hub 的 HTTP 端点与 WS 链路 |
| `make test-web` | Web 桥 Lua 适配层（假 `soluna.netjs`） |
| `make test-match` | 房间服协议 + 双 Lua 客户端对打 300 帧 |
| `make autotest` | 窗口内跑关，读 `[STATE]` 断言 |
| `make verify` | 交付前门禁（`test` + 各 audit + `test-match`） |

- 新行为先写用例；修 bug 的用例要能在旧代码上复现。
- 测试服务器统一放 `tools/`（`http_echo_server.py`、`ws_echo_server.py`、`debug_hub.py`）。
- 改网络/渲染必须跑全量。

## 8. 确定性四条（帧同步 / 回放）

`src/battle/` 的任何改动都要满足：

1. **步长固定**：只按整帧推进，逻辑层不读真实时钟、帧率、`os.time()`、`math.random()`。
2. **随机只看关卡 seed**：全部走 `World.rng`；新随机源加到 `World` 上。
3. **遍历顺序固定**：世界数组按 `ipairs` 处理；哈希/比对同序，不遍历 `pairs`。
4. **只经由命令改世界**：输入走 `Host:submit(cmd)` → `lockstep` → `Host.apply_cmd`；
   直接改 `world` 只能用于 `PVZ_LEGACY_BATTLE=1` 排查。

取证：`tests/host.lua`（同 seed 同命令 → 同哈希、卡帧、回放）与
`tests/match/lua_dual.lua`（真 WS 双开 300 帧）。

## 9. 文档与 Git

- `docs/` 一题一文：规范（本页）、引擎约束（engine-notes）、网络（network）、
  流式资源（asset-streaming）、历史问题（issue-*）。路径、命令、协议变更当次提交更新。
- 分支 `main`；提交信息 `type(scope): 中文摘要`，type 取
  `feat|fix|refactor|test|docs|chore`。
- 生成物与本地产物不入库：`gen/`、`build/`、`.shots/`、`website/public/{game,runtime}`。
- submodule 只改指针，不改内容；上游修复后删补丁并同步 `patches/*/README.md`。
- 不提交私钥、token、`.env`；只提交公开的 CA bundle。

## 10. 已知例外

- DNS 解析在 `lsocket.connect` 内同步（纯 IP 走 `AI_NUMERICHOST` 不解析）；
  正式联网前需预解析或换异步方案。
- Web 没有原生 TCP：HTTP/WS 走浏览器消息桥，协议实现分叉为 `webws` / `webhttp`。
- TLS 不做 OCSP/CRL、SPKI pinning、客户端证书；吊销不在范围内。
