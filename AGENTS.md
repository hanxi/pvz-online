# AGENTS.md

给在本仓库里工作的编码 agent 的操作说明。先读这一页，再读
[`docs/conventions.md`](docs/conventions.md) 与 [`README.md`](README.md)。
机制已实现/未实现的清单与建议顺序见 [`docs/mechanics-status.md`](docs/mechanics-status.md)。

## 项目概览

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask，Lua 5.5）的
植物大战僵尸复刻：单线程渲染循环，逻辑固定 60Hz，网络层自研（HTTP / WS / TLS）。

## Soluna 改动原则

**默认使用项目固定版本的原版 Soluna。引擎补丁只用于已证实且无法在项目侧妥善解决的上游问题。**

1. **先理解设计意图。** 确认 `3rd/soluna` 固定的提交和实际运行的版本。一起读相关实现、调用方、
   上游示例或测试，必要时查提交历史和维护者讨论。弄清接口负责什么、调用方要满足什么约束、
   当前行为在哪一层决定，再用原版引擎做最小复现。
2. **先试项目侧方案。** 检查现有配置、公开 API、extlua 材质以及 Lua 或 Web 壳的接入点。
   对可行方案做最小验证，比较效果和兼容性。上游已有修复时，评估升级固定版本的成本。
3. **复查实现方向。** 回到用户要的结果，检查原方案是否选错了抽象层、违反了引擎约定，
   或为局部效果改变了全局行为。调用方式、材质划分、坐标空间或资源生命周期出了问题，
   就先修对应层的设计，再验证结果。
4. **最后评估补丁。** 按上游约定使用时仍能复现缺陷，且实测表明项目侧的候选方案无法满足需求时，
   才写最小补丁。把复现方法、上游预期、试过的方案及其限制、补丁影响和撤销条件写到
   [补丁说明](patches/soluna/README.md)，用回归用例验证修复和相关行为。
   补丁放 `patches/soluna/`，验证能应用到干净的固定版本，并保持 native 与 Docker runtime
   的应用流程一致。

### 已撤销的补丁

当前固定原版 Soluna `c7b9100`，没有生效的本地补丁。
Android 用 luamake 调上游 `libsoluna_android` 目标，自有模块在 `platform/android/make.lua`；
不再维护 CMake 或自有 C 启动桥。

- **`0006-android-native`**：上游 `62c4168` 已支持 GLES3、NativeActivity、APK 路径与 URL 分发。
- **`0007-sdftext-color-uniform`**：上游 `050ae17` 用 `unpackUnorm4x8` 修复 SDF 文字颜色解包。
- **`0004-web-highdpi`** 改了引擎的尺寸、投影和输入坐标。已有的 `high_dpi : true`
  配合 Web 壳提高 DPR 就能给文字和精灵超采样。圆角边缘用项目自己的 SDF 处理。
  遇到高清或抗锯齿问题，先查现有配置和图元的绘制方式。[圆角抗锯齿说明](docs/issue-ui-antialias.md)
- **`0005-drawmgr-external-group`** 修改了引擎对贴图和无纹理圆角的分批规则。
  Soluna 本来就按材质 ID 分批，`extlua_material` 也支持注册多个材质。
  分别注册 `perspective_quad` 和 `sdf_rrect` 就能解决。遇到合批问题，先核对项目如何划分和提交材质。
  [Soluna 讨论 #131](https://github.com/cloudwu/soluna/discussions/131#discussioncomment-20324841)

## 首次准备

```sh
./tools/setup_dev.sh   # 幂等：submodule + Python 依赖 + 引擎 + 资源 + 网络模块
```

- 脚本兼容 Linux / macOS；Python 依赖缺失会自动 `pip install`，`--no-install` 只检查。
- Linux glibc < 2.38（如 Ubuntu 22.04）时预编译 luamake 跑不起来：加
  `--skip-engine` 只初始化资源与网络模块，或走 Docker Web 版。
- 不想在本机装工具链时，用 Docker dev 容器跑同一套目标：`make dev-test` /
  `make dev-verify` / `make dev-make ARGS="test-tls"`（实现是 `tools/dev.sh`）。
  容器只给无头测试与 Web 开发，不替代 native GUI。
- 手动等价：`make setup` → `make engine` → `make data assets rigs` → `make lsocket tls`。
- Python 需要 Pillow + numpy（`make assets`）与 fonttools（`make font`）。
  Makefile 会自动挑解释器，可用 `PYTHON=...` 覆盖。
- 默认全量清单：631 个实体（516 植物 / 113 僵尸 / 2 道具），仓库内 629 套骨 架，
  21 个包 / 23 页 ≈ 368MB 常驻显存。只要最小清单时
  `make data assets rigs ASSETS_MINIMAL=1`，但场上会大面积没外观。
- 宿主测试不用另装 Lua：`make test` / `test-match` 会自动从
  `3rd/soluna/3rd/lua` 编 `build/bin/lua`（5.5.1），C 模块用同一份头文件。

## 常用命令

| 命令 | 用途 |
| --- | --- |
| `make setup` / `make setup-dev` | 同步 submodule / 一键初始化开发环境（`ARGS=` 透传） |
| `make dev-test` / `dev-verify` | Docker 工具容器里跑 `make test` / `make verify` |
| `make dev-make ARGS="…"` | 容器内任意 make 目标；`dev-shell` 进容器，`dev-clean` 删镜像 |
| `tools/dev.sh web` | 等价 `make web-dev`（宿主仍需 python3 生成站点清单） |
| `make engine` / `make web-ext` | native 引擎 + pvzmat / wasm 运行时 + side module |
| `make engine-patches` | 幂等应用仓库已有补丁。由 `engine` / `web-ext` 自动调用 |
| `tools/run_web.sh` | Web 一键：构建镜像 + 起容器 → `http://localhost:8090` |
| `make web-dev` | 不重建镜像，挂载工作区；`WEB_ARGS="--watch"` 自动重算清单 |
| `make font` | 完整 Noto 源字体 → `build/fonts` 小字库 |
| `make audit-font` | 字库覆盖检查（改了文案没重跑 `make font` 时失败，`verify` 首步） |
| `make host-lua` | 从 `3rd/soluna/3rd/lua` 编测试用 Lua 5.5 → `build/bin/lua` |
| `make test` | 纯 Lua 逻辑 / JSON（内容、IZ 构建、帧同步、UI、音频） |
| `make test-match` | 房间服协议 + 双客户端对打 300 帧 |
| `make verify` | 一键门禁：`audit-font` + `font` + `test` + `verify-levels` + 各 audit + `test-match` |
| `make verify-levels` | 297 关各跑 1800 tick |
| `make parity` / `make units` | 生成 `docs/parity-levels.md` / `docs/units-ledger.md` |
| `make audit-content` | 297 关 / 482 植物 / 121 僵尸 / 20 场景一致性 |
| `make audit-visuals` | `src/` 彩色 quad 占位计数（基线只减不增） |
| `make atlas-report` / `atlas-projection` | 图集页数/显存、骨架投影预算 |
| `make facing-layers` | 竖版方向图切层（`build/facing` + `gen/data/facing_layers.lua`；`make assets` 已自动先跑） |
| `make audit-atlas` | 显存门禁（默认 512MB，`AUDIT_VRAM_MB=` 可调） |
| `make audit-assets` | `assets/` 闭包外文件为 0 + `assets.lock.json` 指纹一致 |
| `make audit-stream` | 分包文件齐全、实体都有包、`stream.lua` 与 `stream_plan.json` 一致 |
| `make assets-full` | 重建 refs 清单 + 图集 + rigs（`ASSET_SRC=` 指向外部快照） |
| `make assets STREAM_MODE=all` | 构建期关掉边玩边下 |
| `make assets INITIAL_LEVELS=N` | 前 N 关用到的包标 `initial`（手机小包） |
| `make stream-packs PACK=full\|small` | 整包 / 小包清单（需先 `prepare:runtime`） |
| `make assets-prune` / `assets-update` | 列冗余（加 `--write` 真删）/ 重写 lock |
| `make test-http` / `test-ws` / `test-tls` / `test-hub` / `test-web` | 网络各层 |
| `make autotest` / `make perf` | 窗口内跑关断言 / 帧时间基准（沙箱外） |
| `make anim-review` / `seam-verify` | 骨骼逐帧审核 / 叶尖缝门禁 |
| `./run.sh` / `play.cmd` / `make hub` | 启动（`PVZ_SCENE=battle PVZ_STAGE=1018`）/ Windows 原生启动 / 调试 hub |

调试环境变量见 README「调试接口」。

## 目录与禁区

```
src/       Lua 运行时（唯一会被 require 的源码根）
clibs/     自有 C 模块：tls / lsocket / netjs（wasm 桥）/ pvzmat（材质）
3rd/       vendored submodule（soluna / lsocket / mbedtls / jsonlua）
patches/   上游补丁目录与历史记录
platform/  Android 原生接入与 Web 试玩壳，共用 src/ 和素材
website/   官网首页、介绍和下载入口
assets/ data/  素材与配表快照（629 套骨架、7475 张部件、549 张立绘、19 张背景）
gen/ build/    管线生成物
```

`assets/` 是**闭包快照**：`portraits/client`、`backgrounds/client`、`anim-rigs`、
`anim-parts` 由 `tools/check_assets.py` 按清单校验，`assets.lock.json` 记 files/bytes
与清单 sha256。原始解包源在仓外且已 gitignore，重建前看 `assets/SOURCE.json`。

**工作区约束**

- 不要手改 `gen/`、`build/`、`platform/web/public/{game,runtime}`（生成物且已 gitignore）。
- 不直接编辑 `3rd/` 下的 submodule。Soluna 按上面的改动原则处理，其他上游补丁放到
  `patches/<module>/` 并更新说明。
- 同步 submodule 用 `make setup`。遇到 `modified content` 先核实具体差异和来源。
  禁止用 `git submodule update --force` 覆盖现有改动。
- 不要提交 `.shots/`、`gen/`、`build/`、私钥、token。
- 不要改 `tests/` 的断言来让测试变绿；先确认实现错还是语义变了。

## 临时文件与清理

- 临时物只放 `tmp/agent-XXXXXX/`，全程复用，并
  `export TMPDIR="$RUN_TMP" TMP="$RUN_TMP" TEMP="$RUN_TMP"`；不要落到 `/tmp`、家目录或仓库根。
- 开工时只清理 24 小时以上的 `tmp/agent-*` 目录，收尾清理本次目录。
  `tmp/` 里还有解包源（如 `tmp/pvz4.1.apk`），禁止整目录删除。
- 用 `trap 'status=$?; rm -rf -- "$RUN_TMP"; exit "$status"' EXIT HUP INT TERM`；
  收尾实际确认已删，删不掉的报出路径。
- 任务自建容器/镜像/网络/卷加 `codex-tmp-` 前缀与 `com.openai.codex.managed=true` /
  `com.openai.codex.run=<run id>` 标签，容器用 `--rm`；收尾只按标签清理，先容器后网络/卷/镜像。
- 禁止 `docker system prune` / `image prune -a` / `container prune` / `volume prune`；
  不要删共享基础镜像。

## 代码约定（摘要）

- Lua：**制表符缩进**、模块返回表、`M.new` 构造、错误返回 `nil, err`、中文注释写原因、
  禁止全局变量、`require "src.xxx"`。
- C：`clibs/<mod>/` 实现 + `*_extlua.c` 包装；userdata 挂 `__gc`/`__close`；
  缓冲有上限；跨边界字符串拷贝。
- 网络：transport 只有 `status/recv/try_send/close`（+ `error/error_kind`），禁止阻塞；
  协议行为改动必须补测试。
- 生成链：`.dl` 与配表由 `tools/*.py` 生成，改数据从脚本入手；骨架/部件从 APK 补导走
  `tools/import_apk_rigs.py`（需要 `pip3 install UnityPy==1.10.18`，默认只报告）。
- 提交信息：`type(scope): 中文摘要`（feat/fix/refactor/test/docs/chore）。

## 验收清单

1. 改动相关测试全绿。网络或渲染改动跑 `make test test-http test-ws test-tls test-hub test-web`，
   交付前跑 `make verify`。
2. 新增和修改的行为有对应用例。修复缺陷的用例能在旧代码上复现。
3. 路径、命令、协议或目录变动时，同步更新 `docs/` 与 README。
4. 检查 `git status`，确认只有预期改动且生成物未入库。确认本次临时目录和 Docker 资源已清理。
5. 一次提交只做一件事，提交信息符合上面的格式。

## 排查速查

### 构建、素材与关卡

| 现象 | 原因 / 处理 |
| --- | --- |
| `ModuleNotFoundError: PIL / numpy` | `make assets` 需要两者；Makefile 自动挑解释器，或 `PYTHON=/usr/bin/python3 make assets` |
| `ModuleNotFoundError: fontTools` | `make font` / `make data` 需要：`pip3 install fonttools` |
| `lua.h: No such file` / `version mismatch 505.0 vs 504.0` | 测试统一用 `build/bin/lua`（soluna 自带 5.5）；跑 `make host-lua`。不要用系统 5.4 头文件编 C 模块再喂给 5.5 |
| 字体很大 / Web 首屏仍带 9MB 字体 | 源字体只作构建输入：`make font` 裁到 `build/fonts`（约 0.7MB），站点只带裁后文件 |
| `make engine` 卡在 submodule | 用 `make setup-dev`；它会用临时 git config 避开全局 https→ssh 改写 |
| `GLIBC_2.38 not found` / `CXXABI_1.3.15` | 预编译 luamake 需要 glibc ≥ 2.38；用 Ubuntu 24.04+，或 `make setup-dev ARGS="--skip-engine"` 后走 `tools/run_web.sh` |
| `subprocess::spawn: No such file or directory` | 缺 ninja：Linux `apt install ninja-build`，macOS `brew install ninja` |
| `make rigs` 报 `anim-rigs/Xxx.json` 不存在 | 清单文件名要与 `assets/anim-rigs/*.json` 对齐；从外部快照刷新用 `ASSET_SRC=...` |
| `gen/rigs/tier_*.lua` 被离线工具当骨架 | `audit_rigs.lua` / `seam_scan.py` 已跳过 `tier_` 前缀；新增工具同样过滤 |
| 植物/阳光/卡面/图标周围出现矩形亮线或半透明暗边 | Soluna `f43453b` 已修复空白图集页初始化。先确认运行时已用当前引擎重建。按内容尺寸打包并保留原始 pivot。从选关页进入 `100093`，复测 1366×768 DPR 2 和 1280×720 DPR 1。[原因和验收步骤](docs/issue-texquad-uv-bleed.md) |
| 换关后植物/背景周围多出一块淡色矩形 | 外部材质 stream 缓存没按图集代数失效：`load_sprites` 重排末页会改同一 sprite 的 uv，把 uv 烘进 stream 的缓存（`rig.lua` 的 `ext_streams`、`battle.lua` 的 `bg_streams`）必须比较 `sprites.epoch` 后整体重建。回归在 `tests/render.lua` |
| 显存暴涨 | 图集总量在构建期定死；看 `build/atlas/budget.json` 与 `make atlas-report`，不要恢复“每实体一个 .dl” |
| `make audit-assets` 报闭包外文件 / 指纹不一致 | 前者 `make assets-prune` 确认后 `--write`；后者 `make assets-update`；两者都要重跑 `make verify` |
| 素材升级后页面/图集没变 | 确认跑了 `make assets rigs`，并 `make assets-update` |
| 实体在关卡里隐形 | `python3 tools/check_data.py` 看 `no_art`（当前 9 个 / 594/603 可见，全是塔防 `Tower_*`）；`src/view/actors.lua` 会退到立绘，仍隐形才是真缺美术 |
| 按名字在 APK 里找不到某个实体的美术 | 客户端拼写与关卡 id 不一致：`BloverPumpkin` / `LanternMagnet` / `SquashPumpkin` / `ScaredySun` / `BigGatlingPea` / `CactusStar` / `PiackaxeStar` / `HugeNut` / `BucketFume` / `ThreeNut` / `TorchMine` / `ProtalPea`。用 `tools/import_apk_rigs.py`（`ANIMATED`/`REST_ONLY` 表 + `--self-check`），**骨架文件仍以关卡 id 命名** |
| 卡面只有文字、立绘区空白 | 缺 portrait 时 `Hud:card_visual` 用骨架 idle 首帧兜底；两者都缺才空（小清单构建会出现） |
| 关卡 `prePlant` 落到草坪外 | 客户端数据允许；validate 只告警，构建时按场景行列裁剪 |
| IZ 关报 `mower` 或打不过 | IZ 没有割草机（`world.mowers = {}`）；关卡难度未复制客户端系数，基准通关率见 `docs/iz-balance.md` |
| 卡牌冷却导致自动打法种不下同类植物 | 固定卡栏按 kind 记冷却，冒险主副卡各按卡槽结算；自动打法默认用主卡 |
| 关卡实体数对不上 312/114 | 闭包含 `prePlant` / `izPlants`，实际 482 植物 / 121 僵尸 |
| 关卡列表把 `level1` 排到最后 | 排序用 `stages.lua` 的 `order`，不是 client id |

### 渲染与 Web

| 现象 | 原因 / 处理 |
| --- | --- |
| 骨骼镜像缺缩放 / `Can't load extlua pvzmat` | native 跑 `make pvzmat`，wasm 跑 `make web-ext`；`main.game` 必须保留 `extlua_preload : pvzmat` |
| Web 报 `No preload extlua 'ext.material.sdf_rrect'` | `bin/wasm/pvzmat.wasm` 是 gitignore 的产物，比 `clibs/` 旧就缺新注册的模块：`make web-ext` 重编；`--dev` 下 `tools/run_web.sh` 已自动用镜像的 side 阶段重编 |
| 启动期报错后整页无响应、F5 也没用（只能开新标签） | `src/main.lua` 是 ltask 的 start 服务，抛错会让它退出，wasm 主线程卡在帧握手、旧文档卸载不掉。启动期由 `src/main.lua` 的 xpcall 兜底 + 返回空回调，错误以 `[BOOT]` 上屏；运行期的帧/输入回调由 `src/boot/guard.lua` 逐帧兜住（`[FRAME-ERR]`/`[INPUT-ERR]`，同一错误限流），服务不再退出，改完 F5 就能重来。Lua 的 print 会被 ltask 日志服务加 `[时间][级别]` 前缀，站点壳按行内标记定位，别用 `startsWith`/`^` 锚定。回归在 `tests/boot.lua` |
| Web 上 `PVZ_STREAM=0` / `PVZ_ATLAS_TRACE=1` 不生效 | wasm 里 `os.getenv` 读 `Module.ENV`；用 query string（`?pvz_stream=0`），由 `platform/web/src/main.ts` 注入 |
| 选关页所有卡都挂「已通关」/ `save.json` 变成几 MB | `cleared` 用数字 id 当键时，`3rd/jsonlua` 会按数组写成 `[null … null, 记录]`，回读的 `json.null` 占位又被当成通关记录（赢一关 = 小于该 id 的关卡全通关），多轮读写下占位还会被回收成密集的 `{stars=1,time=0}`。落盘键必须转字符串（`Save.save` 的 `to_disk`）；读档只认 `time > 0` 且 id 在内容表里的记录，其它一律丢掉并在加载时直接重写清洗。回归在 `tests/save.lua` |
| Web 刷新后进度/设置全丢 | Lua 的 `io` 只落 MEMFS：要靠站点壳把 `save.json` 镜像进 `localStorage`（`platform/web/src/save.ts`）。壳在启动前灌回 MEMFS，靠 `[SAVE-OK]` 标记回写；这个标记只在 `PVZ_SAVE_STORE=1`（`SAVE_ENV`）时打，native 不打。隐私模式/禁用存储只告警不落盘，控制台看 `[save]`。清站点数据等于删档 |
| 想清进度重玩 | 设置页「存档」行的「清除进度」要点两次（3 秒内确认），只重置通关/金币/成就/统计/tips，语言与音量保留；实现是 `Save.clear_progress`（回归在 `tests/save.lua` / `tests/scenes.lua`） |
| Web 进关卡卡在进度条 / 实体隐形 | 跑 `make audit-stream`；按 `make data assets rigs` 重生成，检查 `build/stream_plan.json` 不是旧的 |
| Web 点开始/选关后整页卡死 | 装包与 `enter` 不能在输入回调里让出；`src/app.lua` 用 `pending`/`entering` + `App:gate_frame`，回归在 `tests/app.lua` |
| Web 上按 Esc / 点退出后画面定格、只能刷新 | 场景里不要直接 `require("soluna.app").quit()`；退出统一走 `src/platform.lua`：wasm 先停 BGM、只打 `[QUIT]` 标记，由站点壳 `window.close()`（浏览器只允许关脚本自己开的窗口，拦下时切「已退出」结束页），native 才真关窗口。主菜单 Esc 不做事，退出入口在设置页 |
| `--dev` 改站点壳不生效 | 壳来自镜像；改 `platform/web/src/*.ts`、`index.html` 要正常构建一次镜像 |
| `--dev` 报 `create mountpoint … read-only file system` | 父目录是只读挂载；`tools/run_web.sh` 已在 `build/dev/html/game/` 占出挂载点，别删这一步 |
| 8090 被占 / 地址漂到 8100 | 重跑会先删同名容器与占着目标端口的本项目容器（`pvz-web-*` / 同镜像），固定回原端口；别用 `--port` 绕过，否则浏览器还开着旧地址。仍占用说明是别的进程，按打印的 pid 处理 |
| Web 首屏仍拉 `battle_*` | `manifest.json` 还是扁平数组：重跑 `prepare:runtime`；不要误删 `build/stream_plan.json` |
| Web 黑屏 / 只有画布 | 正常启动前只有 canvas；加载页在 `platform/web/index.html`，背景缺失会退回绿色渐变。手机的横屏提示在最上层（`z-index` 15），加载失败的错误条在它之上 |
| Web 进游戏几秒后才有 BGM | 音频在后台层；`src/audio/audio.lua` 的 `tick` 会重试；一直无声看 `[AUDIO] music 失败` |
| Web UI 圆角有台阶 | 圆角走片元 SDF（`clibs/pvzmat` 的 `rrect`），不依赖超采样；文字/精灵靠 `main.game` 的 `high_dpi : true` + 站点壳抬 DPR（`?pvz_ss=1` 回退）。原理见 [docs/issue-ui-antialias.md](docs/issue-ui-antialias.md)；不要改回 `sample_count=4` |
| 回退横条路径漏缝 / 描边不均 | 只在单测 / 没编 pvzmat / `PVZ_UI_SDF=0` 时才会走到：band 按整窗口像素切、在 `layer(1.0001/S)` 里画，rim 内圈高是 `h - 2*rim`、`rim_px = round(rim*S)` 上下共用。回归在 `tests/ui.lua` |
| 主菜单或选关的圆角整批消失 | 材质纹理槽的 view 被 GC（`bindings` 只存裸句柄）或从未绑过。圆角的占位 view/image 挂在 `src/material/pvzmat.lua` 返回表的 `keepalive` 上。native 可用 `PVZ_UI_SDF=0` 回退 |
| 圆角被按 premultiplied 画（投影发黑） | 确认无纹理的 `sdf_rrect` 与带纹理的 `perspective_quad` 各用独立的材质 ID，Soluna 由此分批 |
| 顶栏盖住第 1 行高僵尸 | `hud:draw_band` 必须在世界层之前画；卡片/阳光/暂停再压在世界之上 |
| 竖版角色不动 / 只有整张静态图 | 方向图要先经 `tools/facing_layers.py` 切层（`make assets` 会自动先跑），运行时 `src/view/facing_rig.lua` 按父子挂点摆动；任一层图没进图集时会整套退回静态方向图。接缝位置不对用 `tools/manifest/facing_layers.json` 覆盖（`seams: []` 强制不切层）。回归在 `tests/portrait_gates.lua` 第 8 组（单个实体在动）与第 10 组（**每条**映射在整个周期 8 个相位里姿态都在变、摆幅都 < 20°；采样别只取 t=0 与 t=period/4，整块僵尸 `wave=1`/`freq=2` 在这两点都是 sin 零点） |
| 竖版僵尸被打几下后变回侧视骨架 | `src/view/actors.lua` 的 `facing_intact` 只对死亡 / 机器 / 撑杆 / 跳起 / 被扔回退：掉臂（本体血量低于 2/3，几发豌豆就触发）与掉防具仍用方向图，否则竖版僵尸后半辈子都是侧视图、也丢掉分层动作。代价是方向图画不出掉臂；回归在 `tests/portrait_gates.lua` 第 9 组 |
| 僵尸被打掉手臂没变化 / 找不到断臂动画状态 | 原版不是独立动画状态：`Zombie.BodyTakeDamage` 在本体严格低于 2/3 且没有二类护甲时置一次 `loseHand`，隐藏 `ZombieHand` 标签的外臂下段/手掌，并把 `ZombieArmUpper` 的上臂换成 `upper2` 骨茬图。逻辑在 `world.lua` 的 `reduce_zombie_hp`（记 `zombie.lose_hand`）；隐藏与换图规则在 `tools/arm_loss.py`，由 `atlas_plan.py` / `export_rig.py` 写进 `gen/rigs` 的 `arm_loss`，`actors.lua` 据此设置 `rig.hidden_parts`/`sprite_overrides`。改规则后跑 `make assets rigs`。`attack_lose` 是旗手状态片段，不要当断臂用；特殊变体（读报/橄榄球/杰克逊/气球/海豚/潜水/撑杆跳/小丑等）的规则与从 APK 补过的替换贴图在 `tools/arm_loss.py` 与 `assets/anim-parts`；回归在 `tests/zombies.lua` / `tests/render.lua` |
| 植物落点与地砖错位 | 6 行泳池网格是 172 + 6×156；`board.lua` 只容忍半格溢出，不要整图压矮 |
| 阳光是黄球 / 割草机很小 / 种下去没有土 | 太阳三层叠图（`Sun1/2/3`）；割草机按格子缩放并对齐图右缘；种植**没有**入土动画（客户端植物骨架只有 idle/shoot），土味全在 `battle.lua` 的 `spawn_dirt` 崩土颗粒里，别在 `actors.lua` 加位移/缩放/裁剪 |
| 向日葵的阳光原地出现 / 植物脚下一个黄球 | 冒险中的 `CoinSun` 先抛落再飞向阳光栏。初速 `(Random.Range(-1.5,1.5), 4.0)`、重力 12、落地线在出生点下方 0.5，均使用 Unity 世界单位。`Producer.SunBright` 的亮度交给 `perspective_quad` 材质，产出的阳光单独绘制。详见 [4.1 阳光取证](docs/fusion-4.1-runtime.md#冒险植物阳光与阳光弹掉落) |
| 豌豆命中是一大团绿色星形爆炸 / 寒冰命中几乎看不见 | 原版命中都是 ParticleSystem（6 颗粒子 + `UVModule` 的 Sprite 列表），不是整帧翻页：豌豆用 `豌豆破裂_4/5/6`、寒冰 `SnowPea_splats`、星星/黄油 `Star_particles`、甜瓜 `Melonpult_particles_0`、玉米 `Cornpult_kernal`。参数见 `battle.lua` 的 `HIT_BURST`；用 `tools/inspect_apk_effects.py --list/--find` 核对，粒子大小由 `startSize` 定、与原图分辨率无关。弹种→枚举的映射用 `tools/inspect_il2cpp_calls.py --callee CreateParticle.SetParticle --enum ParticleType --caller '^Bullet_'` 反查 |
| 选卡后没有跟随预览 | `draw_hover` 用 `Actors:draw_ghost` 画骨架首帧；别只画格子高亮 |
| 手机点哪儿都没反应 | wasm 的 sokol 只发 `touch_begin/moved/end` 且 `preventDefault`；`src/app.lua` 的 `cb.touch_*` 翻译成鼠标，删掉就全平台不可点 |
| 手机竖屏只看到窄带 | 版面是 1920×1080 横版；`platform/web/src/mobile.ts` 先试全屏 + `orientation.lock('landscape')`（Android Chrome），锁不住（iOS Safari）才在顶部浮一条提示；主屏启动靠 `manifest.json` 的 `orientation` |
| 设置切 English 后中文变方框 | zh/en 共用一组带拉丁字形的 CJK 候选；切语言要 `i18n.set_lang` + `fonts.load` + `text.init` + `text.clear` |
| 新加文案里某个汉字显示成方框（其余字正常） | `build/fonts` 还是旧子集：改了文案没重跑 `make font`。`make audit-font` 会打印缺字和来源文件；Web 端字体已不走 24h 缓存（`platform/web/_headers`），但重建后仍要重新出站点/镜像 |
| 新增界面找不到客户端 UI 图 | `assets/ui` 已删除；全部用 `src/ui/theme.lua` 自绘，玩法美术在 `assets/fx` |
| GUI 截图/启动异常 | 沙箱内 Metal 会偶发白屏；GUI 操作在沙箱外跑 |
