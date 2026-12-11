# AGENTS.md

给在本仓库里工作的编码 agent 的操作说明。**先读这一页，再读
[`docs/conventions.md`](docs/conventions.md)（规范）和
[`README.md`](README.md)（功能与目录）。**

## 项目一句话

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask，Lua 5.4）的
植物大战僵尸复刻：单线程渲染循环，逻辑固定 60Hz，网络层自研（HTTP/WS/TLS）。

## 首次准备

```sh
GIT_CONFIG_GLOBAL=/dev/null git submodule update --init --recursive   # 本机全局 git 会把 https 改写成 ssh
make engine            # 打 patches/soluna/*.patch（幂等）+ 编引擎 + extlua sample
make data assets rigs  # 配表/图集/音频/骨骼，产物在 gen/ 与 build/（不入库）
make lsocket tls       # 网络 C 模块 → build/lib/
```

> **Python 需要 Pillow + fonttools**：`make assets` / 立绘类脚本要 `import PIL`，
> `make font`（`make data` / `make assets` 会自动触发）要 `import fontTools`。
> Makefile 会自动挑一个能 `import PIL` 的解释器（含 `/usr/bin/python3`），
> 挑不到时退回 `python3` 并报错，可用 `PYTHON=... make assets` 覆盖；
> fonttools 缺失时先 `pip3 install fonttools`。

> **默认按全量清单打包**：`make assets` / `make rigs` 用 `tools/manifest/rig_entities.full.json`
> （453 植物 / 102 僵尸 = 555 套，覆盖 297 关实体闭包的 92%，18 个包 / 19 页 ≈ 304MB 常驻显存）。
> 只想要 M1 那五个小样时 `make data assets rigs ASSETS_MINIMAL=1`——构建快、产物小，
> 但卡面会留白、场上一大批植物没有外观（见「已知坑」）。

## 常用命令

| 命令 | 用途 |
| --- | --- |
| `make web-ext` | wasm side module（骨骼镜像材质 + netjs 网桥）→ `bin/wasm/pvzmat.wasm`；需 emsdk 在 PATH |
| `make engine-patches` | 幂等把 `patches/soluna/*.patch` 打进 `3rd/soluna`（`engine` / `web-ext` 已自动依赖；Dockerfile 的 runtime 阶段做同样的事） |
| `tools/run_web.sh` | Web(wasm) 一键：构建镜像 + 起容器 → http://localhost:8090（`--no-build` 跳过构建，`--detach` 后台） |
| `make web-dev` | 开发模式：不重建镜像，仓库 `src/` `gen/` `build/atlas` 直接挂进容器，改完刷浏览器；`WEB_ARGS="--watch"` 自动重算清单 |
| `make font` | 完整 Noto Sans SC 源字体 → `build/fonts/NotoSansSC-Regular.ttf`（按文案裁剪，约 0.7MB） |
| `make test` | 纯 Lua 逻辑/JSON（无 IO），最快的回归（含帧同步与 IZ 基准通关率 ） |
| `make test-match` | 联机：房间服协议（Python）+ 双 Lua 客户端真对打 300 帧 |
| `make verify` | 一键门禁：`test` + `verify-levels` + `audit-content` + `audit-assets` + `audit-visuals` + `audit-atlas` + `audit-stream` + `audit-rigs` + `test-match` |
| `make verify-levels` | 297 关构建 + 各跑 1800 tick（零 GUI，约 1.3s） |
| `make parity` | 关卡台账 → `docs/parity-levels.md`（口径/分章/逐关速览） |
| `make audit-content` | 297 关 / 482 植物 / 121 僵尸 / 19 场景的一致性门禁 |
| `make units` | 实体台账 → `docs/units-ledger.md`（骨架/立绘/数值齐备度） |
| `make audit-visuals` | `src/` 里彩色 quad 占位计数（基线只减不增） |
| `make atlas-report` | 图集预算：每包精灵数/页数/显存估算 |
| `make atlas-projection` | 骨架投影预算（默认工程内 554 套；`ATLAS_SRC=` 可指更大的 anim-rigs） |
| `make audit-atlas` | 显存门禁（默认 512MB，`AUDIT_VRAM_MB=` 可调） |
| `make assets-full` | 全量 555 实体：refs 清单 + 图集 + `gen/rigs`（默认读工程 内 `assets/` 快照）；`make assets rigs` 已是同一口径，本目标用于重建清单/刷快照 |
| `make audit-assets` | 素材快照门禁：`assets/` 里闭包外文件必须为 0，且与 `assets/assets.lock.json` 指纹一致 |
| `make audit-stream` | 流式分包门禁：每包文件都在磁盘上、297 关有骨架的实体都分到了包、`stream.lua` 与 `stream_plan.json` 两份口径一致、tier 聚合表与索引对得上（Web 漏配即隐形） |
| `make assets STREAM_MODE=all` | 构建期关掉边玩边下（启动全量）；默认 `STREAM_MODE=stream` |
| `make assets INITIAL_LEVELS=N` | 小包预置：前 N 关用到的包标 `initial`，手机端只打这些包 |
| `make stream-packs PACK=full\|small` | 打包清单：整包 / 小包的首包与更新包（`tools/stream_pack.py`，需先跑 `prepare:runtime`；口径不对直接报错） |
| `make assets-prune` | 列出 `assets/` 里不在构建闭包内的文件（真删：`python3 tools/check_assets.py --prune --write`） |
| `make assets-update` | 素材变动后重写 `assets/assets.lock.json`（不清 lock 就过不了 `audit-assets`） |
| `make perf` | 帧时间基准，读 `[STATE]` 的 cpu/avg/max（需沙箱外运行） |
| `make test-http` / `test-ws` / `test-tls` / `test-hub` / `test-web` | 网络各层 |
| `make test-tls` 首次会编 mbedTLS，约 30s | |
| `make autotest` | 后台起窗口跑一关，读 `[STATE]` 断言（不截图）；`make autotest ARGS="--stage 1034"` 指定关卡 |
| `make anim-review` | 骨骼动画逐帧渲染 + 可疑帧报告，看 `build/review/index.html`（见 [docs/anim-review.md](docs/anim-review.md)） |
| `make seam-verify` | 叶尖缝回归门禁：白名单部件对有叠压暗线即退出码 1（`make seam-scan` 出候选） |
| `./run.sh` | 正常启动（`PVZ_SCENE=battle` 可跳过菜单，`PVZ_STAGE=1018` 直进指定关） |
| `make hub` | 调试 hub：WS + agent HTTP，127.0.0.1:9527 |

调试环境变量见 README「调试接口」一节。

## 目录与禁区

```
src/       Lua 运行时（唯一会被 require 的源码根）
clibs/     自有 C 模块：tls / lsocket / netjs（wasm 桥）
3rd/       vendored submodule（soluna / lsocket / mbedtls / jsonlua）
patches/   对上游的本地补丁（当前 0003：给 miniaudio 编入 stb_vorbis，否则 ogg 放不了）
website/   wasm 站点壳（只加载预构建运行时）
assets/ data/  源素材与配表快照（含 554 套骨架与 6068 张部件贴图闭包）
gen/ build/    管线生成物
```

`assets/` 是**闭包快照**（只放构建真正引用的文件），不是原始素材堆：
`portraits/client` / `backgrounds/client` / `anim-rigs` / `anim-parts` 由
[`tools/check_assets.py`](tools/check_assets.py) 按清单校验，`assets/assets.lock.json`
记每目录 files/bytes + 清单 sha256。解包源（11061 张部件、1559 套骨架、Spine `anim/`、
`tmp/*.apk`）在仓外且已 gitignore，要重建先看 [`assets/SOURCE.json`](assets/SOURCE.json)。

**不要做**：

- 不要手改 `gen/`、`build/`、`website/public/{game,runtime}`——都是生成物且被 gitignore。
- 不要改 `3rd/` 下的 submodule 内容；需要修上游 → 进 `patches/<module>/` 并更新
  `patches/*/README.md`，`make engine-patches`（挂在 `engine` / `web-ext` 前）与 Dockerfile
  的 `runtime` 阶段都会幂等地打上，两边要同步。
- 不要 `git submodule update --force`：它会把 submodule 工作区冲回 pin，连 `make
  engine-patches` 打上的补丁一起丢。同步子模块用 `make setup`。`3rd/soluna` 显示
  `modified content` 且只有 `src/audio.c`（`git -C 3rd/soluna diff --stat` 能对上
  `patches/soluna/*.patch`）属预期；**改动不止那一处**、或补丁反着摘不掉，才说明有人手改过。
- 不要提交 `.shots/`、`gen/`、`build/`、私钥、token。
- 不要改动 `tests/` 里的断言来「让测试过」；先确认是实现错了还是语义变了。

## 临时文件与清理

- 任务产生的所有临时物（日志、截图、探查脚本、下载、补丁、测试产物）只放
  `tmp/agent-XXXXXX/`：开工 `RUN_TMP=$(mktemp -d tmp/agent-XXXXXX)`，全程复用这一个路径，
  并 `export TMPDIR="$RUN_TMP" TMP="$RUN_TMP" TEMP="$RUN_TMP"`。命令支持显式输出路径时
  优先写到 `$RUN_TMP`，**不要**落到 `/tmp`、`/var/tmp`、家目录、仓库根或 `src/` 下。
- `tmp/` 已 gitignore，不要为清理去改 `.gitignore`；但 `tmp/pvz4.1.apk` 等解包源也在这里——
  **只删 24 小时以上的 `tmp/agent-*`，永不整目录删 `tmp/`，也不碰非 `agent-` 前缀的文件**。
- 用 `trap 'rm -rf -- "$RUN_TMP"' EXIT HUP INT TERM` 在正常结束/失败/中断时清掉本次目录；
  仅当用户明确要求留证物才保留。收尾必须实际看一次文件系统确认已删，删不掉的报出确切路径，
  不要口头声称清理成功。
- 任务自建的容器/镜像/网络/卷同一生命周期：名字加 `codex-tmp-` 前缀，打
  `com.openai.codex.managed=true` 和 `com.openai.codex.run=<run id>` 标签（run id 取 run 目录
  的随机后缀），容器用 `docker run --rm`，compose 用唯一 project 名并 `down --volumes
  --remove-orphans`。收尾**只按这两个标签**清理，且先删容器再删网络/卷/镜像。
- **禁止**用 `docker system prune` / `image prune -a` / `container prune` / `volume prune`
  当清理手段；也不要删共享的基础镜像；无法删除的资源报出名字、ID 和原因。

```sh
RUN_TMP="$(mktemp -d tmp/agent-XXXXXX)" && export TMPDIR="$RUN_TMP" TMP="$RUN_TMP" TEMP="$RUN_TMP"
trap 'status=$?; rm -rf -- "$RUN_TMP"; exit "$status"' EXIT HUP INT TERM
```

## 代码约定（摘要）

- Lua：**制表符缩进**、模块返回表、`M.new` 构造、错误返回 `nil, err`、中文注释写原因、
  禁止全局变量、`require "src.xxx"`。
- C：`clibs/<mod>/` 内实现 + `*_extlua.c` 包装；userdata 同时挂 `__gc`/`__close`；
  所有缓冲有上限；跨边界字符串拷贝。
- 网络：transport 只有 `status/recv/try_send/close`（+`error/error_kind`），禁止阻塞；
  协议行为改动必须补测试。
- 生成链：`.dl` 与配表由 `tools/*.py` 生成，改数据从脚本入手。
- 提交信息：`type(scope): 中文摘要`（feat/fix/refactor/test/docs/chore）。

## 已知坑

| 现象 | 原因 / 处理 |
| --- | --- |
| `ModuleNotFoundError: PIL` | `make assets` 需 Pillow；Makefile 自动挑有 PIL 的解释器，都不行就 `PYTHON=/usr/bin/python3 make assets` |
| `ModuleNotFoundError: fontTools` | `make font` / `make data` 需 fonttools：`pip3 install fonttools`；Dockerfile 的 toolchain 已预装 |
| 字体文件很大 / Web 首屏字体仍 9MB+ | 不要把完整 Noto 源字体直接放进 runtime：`assets/fonts/NotoSansSC-Regular.ttf` 是构建源，`make font` 会裁到 `build/fonts/`（约 0.7MB）；站点只带裁后文件 |
| `make engine` 卡在 submodule / host key | 用 `GIT_CONFIG_GLOBAL=/dev/null` 初始化 submodule |
| macOS 上 sokol-shdc 被 kill | 未签名二进制被 AMFI 杀；临时 `cp bin/sokol-tools-bin/bin/osx/sokol-shdc bin/.../osx_arm64/` |
| 图集 sprite 出现贴边的 1px 暗线/直角（只在植物身上，空草坪同 y 没有） | 内容贴着 sprite 矩形边，最外圈片元越界取到空白。保持 `tools/atlas_plan.py` 的 `PAD = 0`（引擎给每个 sprite 顶/左留 1px 的行为随 pin 一起来）且 `PAD_COPY = False`；**不要开 `PAD_COPY`**，复制边缘会把描边沿矩形拉直成可见的框 |
| 画面卡在某一帧、无 ERROR 日志 | 上游 #128 的味道（同帧多次 `load_sprites` 丢掉前一批页）：pin 已含修复 `f5b0ece`，本项目启动时一次载首屏包、Web 其余按需 ensure；若回退到 `cf34d9f` 及更早版本，需恢复“一帧一包、下一帧才用”（[docs/issue-image-upload-slot.md](docs/issue-image-upload-slot.md)） |
| 第二个包起 `load_sprites` 抛 `is out of dst` | 上游 `76ebe61` 的 `gen_rect_uv` 坐标污染（与 #128 无关），已由上游 `aad3079` 修好；pin 低于 `aad3079` 就会复现（历史上靠本地补丁绕，现已删除） |
| 显存暴涨 | 图集总量在构建期定死，看 `build/atlas/budget.json` 与 `make atlas-report`；不要恢复“每实体一个 .dl” |
| `make rigs` 报 `anim-rigs/Xxx.json` 不存在 | 清单里的文件名要和 `assets/anim-rigs/*.json` 对齐（全量清单用 `<Key>.json` 命名）；从网页版工作区刷新快照走 `make assets-full ASSET_SRC=../public/assets` |
| `make audit-assets` 报「闭包外文件」/「指纹不一致」 | 前者是 `assets/` 里进了没被构建引用的素材：`make assets-prune` 看清单，确认无用后 `--write`；后者是素材或 `rig_entities.full.json` 变了：`make assets-update` 重写 lock（两者都要再跑一次 `make verify`） |
| 素材升级后页面/图集大小没变 | 检查是否跑了 `make assets rigs`（默认全量口径，见「首次准备」），以及 `assets.lock.json` 是否已 `make assets-update` |
| 实体在关卡里隐形 | 骨架清单里没有 rig 的纯数据融合体（`python3 tools/check_data.py` 打印 `visible` 与 `no_art` 名单，当前 590/603、13 个）；`src/view/actors.lua` 会退到卡面立绘做静态兜底，仍完全看不见才是真缺美术；补 `tools/manifest/aliases.json` 或等美术 |
| 按名字在 APK 里找不到某个植物的美术 | 客户端自己的拼写和关卡 id 不一致：`BloverPumpkin`/`LanternMagnet`/`SquashPumpkin`/`ScaredySun`/`BigGatlingPea`/`CactusStar`/`PiackaxeStar`/`HugeNut`/`BucketFume`/`ThreeNut`/`TorchMine`/`ProtalPea`。导出骨架时按人工核对表取 prefab 名（`tools/import_apk_rigs.py` 的 `MAPPING`），**骨架文件仍以关卡 id 命名**（见 README「关卡里的实体 id ≠ APK 里的美术名」） |
| 卡面只有文字、立绘区空白 | 卡面立绘来自 portrait（`assets/portraits/client/`），缺立绘的实体（如 `PeaPuff` / `LilyPad`）由 `Hud:card_visual` 用骨架 idle 首帧兜底；两者都没有才会空。小清单构建（`ASSETS_MINIMAL=1`）会出现大片空白，正常 |
| 关卡 `prePlant` 落到草坪外 | 客户端编辑器允许；`level1288` 在 Day 摆了第 6 行，validate 只告警，构建关卡时按场景行列裁剪 |
| IZ 关窗口内白屏/报错 `mower` | IZ 没有割草机（`world.mowers = {}`），读取前必须判空；已修，回归用例在 `tests/modes.lua` |
| IZ 关打不过 | 客户端关卡按它自己的「推荐难度」调的，本作没复制那套系数；状态与基准通关率见 [docs/iz-balance.md](docs/iz-balance.md) |
| 卡牌「冷却中」导致自动打法种不下第二棵同类植物 | 冷却按 kind 共享（与客户端一致）；写测试/脚本要换植物种类或等 CD |
| 关卡实体数对不上 312/114 | 实体闭包含 `prePlant`/`izPlants`，实际是 482 植物 / 121 僵尸；只按卡池做会漏约 170 个植物 |
| 骨骼镜像缺缩放 | `clibs/pvzmat` 没编或 `main.game` 缺 `extlua_preload : pvzmat`；native 用 `make pvzmat`，wasm 用 `make web-ext` 产出 `bin/wasm/pvzmat.wasm` |
| `Can't load extlua pvzmat`（Web） | 没跑 `make web-ext`，或 `main.ts` 的 `cpath=/bin/wasm/?.wasm` 与 prepare-runtime 的清单不一致；side module 同时注册材质与 `soluna.netjs` |
| Web 上 `PVZ_STREAM=0` / `PVZ_ATLAS_TRACE=1` 不起作用 | wasm 里 `os.getenv` 读 `Module.ENV`，而 emcc 没加 `-s ENV=`；要用 query string（`?pvz_stream=0`），由 `website/src/main.ts` 的 `queryEnv()` 注入 |
| `make rigs` 后 `audit_rigs`/`seam_scan` 报错或把聚合表当骨架 | `gen/rigs/` 里同时有逐实体 `tier_*.lua`（多实体一张表）；`audit_rigs.lua` / `seam_scan.py` 已跳过 `tier_` 前缀，新增工具注意同样过滤 |
| 改了 `entity_bundles.json` 后 Web 上实体动画错乱/丢骨架 | `make assets` 之后没重跑 `make rigs`：tier 聚合表还是旧分组；`make audit-stream` 会报「tier 聚合表条目数与索引一致」 |
| `git status` 显示 `3rd/soluna (modified content)` | `make engine-patches` / Docker 构建打上的补丁留下的 dirty，属预期；用 `git -C 3rd/soluna diff` 比对 `patches/soluna/*.patch` 确认只多了那一份改动，不要 checkout 掉也不要提交 submodule 内容 |
| Web 端 `soluna.netjs` 缺失 | 没跑 `make web-ext`（side module 里的 EM_JS 桥）；不要改回 `--js-library`：pthread 下主线程与 Lua worker 的 JS 实例不共享数组 |
| Web 进关卡在进度条、或场上只有立绘/隐形 | 先看 `make audit-stream`：`gen/data/stream.lua` 与 `build/atlas/*` 不同步（改了实体/清单没重生），或 `build/stream_plan.json` 还是旧的；按 `make data assets rigs` 重跑。调试用 `PVZ_STREAM=0` 对比全量、`PVZ_ATLAS_TRACE=1` 看每次 ensure 的耗时 |
| Web 点「开始游戏」/选关后整页卡死（没有 ERROR 提示，只有进度条或静止画面） | `assets.install` 的 `load_sprites` 会向渲染服务发消息并让出；在输入回调里让出会让主循环跑还没 `enter` 的场景帧（`world`/`lists` 为 nil）→ 每帧抛错。`src/app.lua` 已改为 `pending`/`entering`、装包与 enter 都在 `App:gate_frame` 里；回归在 `tests/app.lua` |
| `--dev` 下改了 `website/src`、`index.html` 不生效 | 站点壳（JS 包 + wasm 运行时）来自镜像，`--dev` 只挂游戏文件；改壳要正常构建一次镜像（或 `--no-build` 前先 build） |
| `--dev` 起容器报 `create mountpoint … read-only file system` | 父目录 `$DEV_ROOT:/usr/share/nginx/html` 是只读挂载，runc 无法在其下 `mkdir` 挂载点；镜像里缺哪个挂载目标（典型是 `assets/audio`，旧镜像没拷）就报这个错。`tools/run_web.sh` 已在 `docker run` 前把挂载点在 `build/dev/html/game/` 里占出来，别把这一步去掉 |
| Web 首屏没变小 / 仍在拉 `battle_*` | `website/public/game/manifest.json` 还是 扁平数组（旧的 prepare-runtime 产物）：重跑 `pnpm run prepare:runtime`；删掉  `build/stream_plan.json` 会主动退回单层，不要误删 |
| Web 首屏一片黑 / 只有画布 | soluna 起来前本来就只有 canvas；加载页是 `website/index.html` 的 `#loading`（背景图由 prepare-runtime 从 `assets/backgrounds/client/scenes/Day.webp` 拷到 `public/loading/bg.webp`）。背景图缺失时退回草坪绿渐变；`--dev` 不挂站点壳，改 `index.html` / `style.css` / `main.ts` 必须重建镜像 |
| Web 进游戏几秒后才有 BGM | 音频已拆出 boot（`audio` = 菜单曲+音效，`audio_bgm` = 其余 BGM 在最后一层），由 `src/audio/audio.lua` 的 `M.tick` 重试接上；一直没声先看 `[AUDIO] music 失败` 与 manifest 里有没有 `audio_bgm` 层 |
| UI 边缘有尖角/斜切 | `theme.chunk` 现在是逐行采样圆弧（radius = h/2 即胶囊），不要再画两级台阶或斜切；新容器统一用 `theme.chunk` / `theme.pill` / `theme.frame`，半径按 `theme.RADIUS` 取 |
| 胶囊/圆角边缘还是有锯齿 | 光有 1px 台阶不够：圆弧左右沿现在是浮点设备 px，不足一像素的两头各补一条 1px、alpha 按覆盖率打折的边条（`round_rect` 的 `span`）。改回「dx 取整、一行一条 quad」就会退回硬台阶；描边跟填充也必须同属一个形状（`opts.rim`），两套 band 网格会让描边忽粗忽细 |
| 圆角在非整数窗口缩放下有台阶，或胶囊/按钮内部有一道 1~2px 横线（悬停时闪，半透明投影上是一道深线） | 引擎对 quad 的「位置」做 1/256 定点截断、「尺寸」走 shader 浮点乘，设计像素建出来的相邻横条会错开 ≤1/256 设备 px。`theme.round_rect` 已改成按**整设备像素**切横条，并在 `batch:layer(1.0001 / S)` 里画（S 由 `Canvas:resize` → `src/core/screen.lua` 同步，换比例时懒重建），相邻横条严丝合缝。不要再在控件里加“压缝条/盖缝条”，也不要把 `1.0001` 去掉（fix12 会落到 4095，尺寸被缩、缝又回来） |
| 胶囊/卡片底边的描边“没了”，底部直接是填充色（胶囊看着“底边是错的”） | `round_rect` 的 rim 内圈底部窗口写成 `h - ui` 了：内圈高度是 `h - 2*rim`，多出来的那一截把整条底边描边盖住。已修为 `inner_h - ui`（`inner_h = h - 2*rim`），`tests/ui.lua` 第 9 组在 S=1 / 0.6648 / 2 / 3 下看守；新增带 `opts.rim` 的形状不要再手写一套内圈 |
| Web 上 UI 圆角/胶囊边缘还是有 1 设备 px 的硬台阶（native 正常） | 自绘 UI 是轴对齐 quad + 解析覆盖率，逐设备像素就是上限；WebGL 默认帧缓冲的 `antialias` 由 `sapp_desc.sample_count > 1` 决定，soluna 默认 1（等于关）。已由 `patches/soluna/0004-web-msaa.patch` 在 wasm 里打开（4 在 WebGL 里只当开关）。改完必须重编 wasm（`make web-ext`）或重建镜像，旧 runtime 不会自动具备；native 故意保持 1x（Metal/GLX 的 sample_count 是实 4x 填充率）。另外 `ROWS_PER_DESIGN_PX` 低于 DPR 时台阶会成倍变粗（旧值是 2，DPR=3 就是 2px 一级），不要调小 |
| 第 1 行的高僵尸被顶栏盖住半截 | 顶栏棕色条（HUD `draw_band`）必须在世界层**之前**画：世界层（植物/僵尸）盖在条上，卡片/阳光/暂停这些控件再压在世界之上（顺序在 `src/scenes/battle.lua` 的 `frame`）。把 `hud:draw` 整体放到世界后面，顶部僵尸就又没了 |
| 植物看着没长在格子里 / 落点与地砖错位 | 6 行泳池的实测网格是 172+6×156=1108，底行本来就被画布切掉 28px（背景美术自己也是这么裁的）。`src/core/board.lua` 只容忍「半步以内」的溢出；以前只要超出 1px 就把整张图等比压矮，第 2 行起每行往上漂 4~5px，正好和背景格线错开 |
| 阳光是一颗普通黄球 / 看着像用错了资源 | 客户端的太阳是三层叠图：`Sun3`（大星芒）+ `Sun2`（小星芒）+ `Sun1`（中心球），见 `assets/apk-manifest.json` 的 `sunParts` 与 `src/view/sun.lua`。只取 `Sun1` 就是 36×36 的亮球 |
| 割草机只有小方块那么大 | `fx_mower` 是 256×213 的正式美术，尺寸按格子走（`board.cw * 0.96`）；以前写死 58×40 的缩放。车身在图右半，位置按「图右缘 = 第一列左沿 + cw*0.14」对齐（`mower.x` 是碰撞中心，-46 起滚），不要再按图左上角贴 x |
| 种下去的植物没有破土动画 | 客户端植物骨架只有 idle/shoot（没有 plant/rise clip），破土靠 `src/view/actors.lua` 的 `sprout()`：起手整株埋到地面线以下（`SPROUT_DEPTH = 1.02`），再用 `soluna.material.clip` 把地面以下裁掉、0.38s smoothstep 顶上来；同时 `battle.lua` 的 `spawn_dirt` 甩出土块（`fx_particles_dirtbig_*` / `dirtsmall_*`，来自 APK 的 dirtbig/dirtsmall 精灵表）。**不要**把埋深调回“露半截”或加缩放弹簧：那会被看成“从土里蹦出来”。clip 材质缺失时退化为纯位移；`PVZ_SPROUT=off` 可关掉对比 |
| 选卡后手上没有跟着鼠标的预览 | `draw_hover` 除了格子高亮，还会用 `Actors:draw_ghost` 把卡对应的骨架 idle/walk 首帧画在光标处（尺寸与场上实体同一口径）；游标在草坪外也照画，与客户端一致 |
| 新增/重命名图集包后 `gen/rigs.lua` 的 `bundle` 还是旧名 | `export_rig` 从 `build/atlas/entity_bundles.json` 读包名：先 `make assets` 再 `make rigs`，顺序反了就是旧名 |
| Web 上完全没有 BGM/音效 | **不是站点路径问题**（那层已修：`assets/audio` 四处口径一致）。真因是引擎：`src/audio.c` 只编了 WAV 解码，`.ogg` 在 native 与 wasm 都回 `MA_INVALID_FILE`（日志 `[AUDIO] music 失败 menu: Invalid file`；音效因为 `pcall` 吞错连日志都没有）。靠 `patches/soluna/0003-miniaudio-vorbis.patch` 编入 stb_vorbis 解决，**改完必须 `make engine` / `make web-ext` / 重建镜像**，旧运行时不会自动具备 |
| 设置页切成 English 后 "简体中文" 变方框 | 英文候选曾是 Arial/Liberation 等纯拉丁字体，soluna 没有逐字回退。现 zh/en 共用同一组带拉丁字形的 CJK 候选与 Noto 小字库；不要再给 en 单独配纯拉丁字体；新增文案后重跑 `make font` |
| 设置页切成 English 后字体/文案不对 | 语言变更要 `i18n.set_lang` + `fonts.load(lang)` + `text.init(ids)` + `text.clear()`；只改 Save 里的 lang 不会重烘 label |
| 新增界面时找不到客户端 UI 图 | `assets/ui` 已整体删除：菜单/选关/设置/HUD/进度条都用 `src/ui/theme.lua` 自绘（quad + 系统字体），不要再把 UI 切片加回图集；玩法美术（太阳/割草机）在 `assets/fx` |
| 关卡列表把 `level1` 排到最后 | 列表顺序用 `stages.lua` 的 `order`（文件名里的关卡序），不是 client id；`level1.txt` 在 client-levels 里没有 id，拿 id 排会落到 100000+ |
| GUI 截图/启动异常 | 沙箱内 Metal 会偶发白屏；GUI 相关操作要在沙箱外跑 |

## 验收清单

1. 改动相关测试全绿；网络/渲染改动跑全量 `make test test-http test-ws test-tls test-hub test-web`，交付前跑 `make verify`。
2. 新增/修改的行为有对应用例；bug 修复的用例能在旧代码上复现。
3. 文档同步：路径、命令、协议、目录变动当次提交内更新 `docs/` 与 README。
4. `git status` 只包含预期文件；生成物与本地产物未入库；`tmp/agent-*` 与本次临时容器已清理（已实机确认）。
5. 提交信息符合 `type(scope): 摘要`，一次提交只做一件事。
