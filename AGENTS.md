# AGENTS.md

给在本仓库里工作的编码 agent 的操作说明。先读这一页，再读
[`docs/conventions.md`](docs/conventions.md) 与 [`README.md`](README.md)。

## 项目一句话

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask，Lua 5.5）的
植物大战僵尸复刻：单线程渲染循环，逻辑固定 60Hz，网络层自研（HTTP / WS / TLS）。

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
- 默认全量清单：573 个实体（468 植物 / 105 僵尸），仓库内 572 套骨架，
  19 个包 / 21 页 ≈ 336MB 常驻显存。只要最小清单时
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
| `make engine-patches` | 幂等打 `patches/soluna/*.patch`（`engine` / `web-ext` 已依赖） |
| `tools/run_web.sh` | Web 一键：构建镜像 + 起容器 → `http://localhost:8090` |
| `make web-dev` | 不重建镜像，挂载工作区；`WEB_ARGS="--watch"` 自动重算清单 |
| `make font` | 完整 Noto 源字体 → `build/fonts` 小字库 |
| `make audit-font` | 字库覆盖检查（改了文案没重跑 `make font` 时失败，`verify` 首步） |
| `make host-lua` | 从 `3rd/soluna/3rd/lua` 编测试用 Lua 5.5 → `build/bin/lua` |
| `make test` | 纯 Lua 逻辑 / JSON（内容、IZ 构建、帧同步、UI、音频） |
| `make test-match` | 房间服协议 + 双客户端对打 300 帧 |
| `make verify` | 一键门禁：`test` + `verify-levels` + 各 audit + `test-match` |
| `make verify-levels` | 297 关各跑 1800 tick |
| `make parity` / `make units` | 生成 `docs/parity-levels.md` / `docs/units-ledger.md` |
| `make audit-content` | 297 关 / 482 植物 / 121 僵尸 / 20 场景一致性 |
| `make audit-visuals` | `src/` 彩色 quad 占位计数（基线只减不增） |
| `make atlas-report` / `atlas-projection` | 图集页数/显存、骨架投影预算 |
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
| `./run.sh` / `make hub` | 启动（`PVZ_SCENE=battle PVZ_STAGE=1018`）/ 调试 hub |

调试环境变量见 README「调试接口」。

## 目录与禁区

```
src/       Lua 运行时（唯一会被 require 的源码根）
clibs/     自有 C 模块：tls / lsocket / netjs（wasm 桥）/ pvzmat（材质）
3rd/       vendored submodule（soluna / lsocket / mbedtls / jsonlua）
patches/   对上游的本地补丁：0005-drawmgr-external-group（外部材质分块）
website/   wasm 站点壳（只加载预构建运行时）
assets/ data/  素材与配表快照（572 套骨架、6290 张部件、548 张立绘、19 张背景）
gen/ build/    管线生成物
```

`assets/` 是**闭包快照**：`portraits/client`、`backgrounds/client`、`anim-rigs`、
`anim-parts` 由 `tools/check_assets.py` 按清单校验，`assets.lock.json` 记 files/bytes
与清单 sha256。原始解包源在仓外且已 gitignore，重建前看 `assets/SOURCE.json`。

**不要做**：

- 不要手改 `gen/`、`build/`、`website/public/{game,runtime}`（生成物且已 gitignore）。
- 不要改 `3rd/` 下的 submodule；修上游 → 放 `patches/<module>/` 并更新说明。
  `make engine-patches` 与 Docker 的 `runtime` 阶段都会幂等打补丁，两边要同步。
- 不要 `git submodule update --force`：会冲掉补丁后的工作区。同步用 `make setup`。
  `3rd/soluna` 显示 `modified content` 是补丁留下的，属预期。
- 不要提交 `.shots/`、`gen/`、`build/`、私钥、token。
- 不要改 `tests/` 的断言来让测试变绿；先确认实现错还是语义变了。

## 临时文件与清理

- 临时物只放 `tmp/agent-XXXXXX/`，全程复用，并
  `export TMPDIR="$RUN_TMP" TMP="$RUN_TMP" TEMP="$RUN_TMP"`；不要落到 `/tmp`、家目录或仓库根。
- `tmp/` 已 gitignore，但里面还有解包源（如 `tmp/pvz4.1.apk`）：只删 24 小时以上的
  `tmp/agent-*`，永不整目录删 `tmp/`。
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

## 已知坑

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
| 图集 sprite 贴边出现 1px 暗线 | 保持 `tools/atlas_plan.py` 的 `PAD = 0`、`PAD_COPY = False`；**不要复制边缘**，会把描边拉成矩形框 |
| 显存暴涨 | 图集总量在构建期定死；看 `build/atlas/budget.json` 与 `make atlas-report`，不要恢复“每实体一个 .dl” |
| `make audit-assets` 报闭包外文件 / 指纹不一致 | 前者 `make assets-prune` 确认后 `--write`；后者 `make assets-update`；两者都要重跑 `make verify` |
| 素材升级后页面/图集没变 | 确认跑了 `make assets rigs`，并 `make assets-update` |
| 实体在关卡里隐形 | `python3 tools/check_data.py` 看 `no_art`（当前 9 个 / 594/603 可见，全是塔防 `Tower_*`）；`src/view/actors.lua` 会退到立绘，仍隐形才是真缺美术 |
| 按名字在 APK 里找不到某个实体的美术 | 客户端拼写与关卡 id 不一致：`BloverPumpkin` / `LanternMagnet` / `SquashPumpkin` / `ScaredySun` / `BigGatlingPea` / `CactusStar` / `PiackaxeStar` / `HugeNut` / `BucketFume` / `ThreeNut` / `TorchMine` / `ProtalPea`。用 `tools/import_apk_rigs.py`（`ANIMATED`/`REST_ONLY` 表 + `--self-check`），**骨架文件仍以关卡 id 命名** |
| 卡面只有文字、立绘区空白 | 缺 portrait 时 `Hud:card_visual` 用骨架 idle 首帧兜底；两者都缺才空（小清单构建会出现） |
| 关卡 `prePlant` 落到草坪外 | 客户端数据允许；validate 只告警，构建时按场景行列裁剪 |
| IZ 关报 `mower` 或打不过 | IZ 没有割草机（`world.mowers = {}`）；关卡难度未复制客户端系数，基准通关率见 `docs/iz-balance.md` |
| 卡牌冷却导致自动打法种不下同类植物 | 冷却按 kind 共享（与客户端一致）；换植物或等 CD |
| 关卡实体数对不上 312/114 | 闭包含 `prePlant` / `izPlants`，实际 482 植物 / 121 僵尸 |
| 骨骼镜像缺缩放 / `Can't load extlua pvzmat` | native 跑 `make pvzmat`，wasm 跑 `make web-ext`；`main.game` 必须保留 `extlua_preload : pvzmat` |
| Web 上 `PVZ_STREAM=0` / `PVZ_ATLAS_TRACE=1` 不生效 | wasm 里 `os.getenv` 读 `Module.ENV`；用 query string（`?pvz_stream=0`），由 `website/src/main.ts` 注入 |
| `gen/rigs/tier_*.lua` 被离线工具当骨架 | `audit_rigs.lua` / `seam_scan.py` 已跳过 `tier_` 前缀；新增工具同样过滤 |
| Web 进关卡卡在进度条 / 实体隐形 | 跑 `make audit-stream`；按 `make data assets rigs` 重生成，检查 `build/stream_plan.json` 不是旧的 |
| Web 点开始/选关后整页卡死 | 装包与 `enter` 不能在输入回调里让出；`src/app.lua` 用 `pending`/`entering` + `App:gate_frame`，回归在 `tests/app.lua` |
| `--dev` 改站点壳不生效 | 壳来自镜像；改 `website/src/*.ts`、`index.html` 要正常构建一次镜像 |
| `--dev` 报 `create mountpoint … read-only file system` | 父目录是只读挂载；`tools/run_web.sh` 已在 `build/dev/html/game/` 占出挂载点，别删这一步 |
| Web 首屏仍拉 `battle_*` | `manifest.json` 还是扁平数组：重跑 `prepare:runtime`；不要误删 `build/stream_plan.json` |
| Web 黑屏 / 只有画布 | 正常启动前只有 canvas；加载页在 `website/index.html`，背景缺失会退回绿色渐变。手机的横屏提示在最上层（`z-index` 15），加载失败的错误条在它之上 |
| Web 进游戏几秒后才有 BGM | 音频在后台层；`src/audio/audio.lua` 的 `tick` 会重试；一直无声看 `[AUDIO] music 失败` |
| Web UI 圆角有 1px 硬台阶 | 圆角默认走片元 SDF（`clibs/pvzmat` 的 `rrect`），不依赖超采样；文字/精灵靠 `main.game` 的 `high_dpi : true` + 站点壳把 DPR 抬到 ≥2（`?pvz_ss=1` 回退对照）。成因/原理见 [docs/issue-ui-antialias.md](docs/issue-ui-antialias.md)；不要改回 `sample_count=4`（对整数像素横条无效） |
| 胶囊/圆角内部有横线或描边缺失 | band 按整设备像素切、在 `layer(1.0001/S)` 里画；rim 内圈高是 `h - 2*rim`。回归在 `tests/ui.lua` 第 9 组 |
| 主菜单/选关的圆角卡片与按钮整批消失（战斗里正常） | extlua 材质纹理槽 1 的 view 被 Lua GC 回收（`bindings` 只存裸句柄，`__gc` 会 `sg_destroy_view`）：占位 view/image 必须挂在 `src/material/perspective_quad.lua` 返回表的 `keepalive` 上；空句柄同样会让 `sg_apply_bindings` 静默失败。紧急回退 `PVZ_UI_SDF=0` |
| 圆角矩形被按 premultiplied 画（卡片投影发黑） | 无纹理图元（`sprite < 0`）不能和有纹理的骨骼部件并入同一次外部材质 draw：`patches/soluna/0005-drawmgr-external-group.patch` |
| 顶栏盖住第 1 行高僵尸 | `hud:draw_band` 必须在世界层之前画；卡片/阳光/暂停再压在世界之上 |
| 植物落点与地砖错位 | 6 行泳池网格是 172 + 6×156；`board.lua` 只容忍半格溢出，不要整图压矮 |
| 阳光是黄球 / 割草机很小 / 没破土动画 | 太阳三层叠图（`Sun1/2/3`）；割草机按格子缩放并对齐图右缘；破土在 `actors.sprout()`，`PVZ_SPROUT=off` 可对比 |
| 选卡后没有跟随预览 | `draw_hover` 用 `Actors:draw_ghost` 画骨架首帧；别只画格子高亮 |
| 手机点哪儿都没反应 | wasm 的 sokol 只发 `touch_begin/moved/end` 且 `preventDefault`；`src/app.lua` 的 `cb.touch_*` 翻译成鼠标，删掉就全平台不可点 |
| 手机竖屏只看到窄带 | 版面是 1920×1080 横版；`website/src/mobile.ts` 先试全屏 + `orientation.lock('landscape')`（Android Chrome），锁不住（iOS Safari）才在顶部浮一条提示；主屏启动靠 `manifest.json` 的 `orientation` |
| 设置切 English 后中文变方框 | zh/en 共用一组带拉丁字形的 CJK 候选；切语言要 `i18n.set_lang` + `fonts.load` + `text.init` + `text.clear` |
| 新加文案里某个汉字显示成方框（其余字正常） | `build/fonts` 还是旧子集：改了文案没重跑 `make font`。`make audit-font` 会打印缺字和来源文件；Web 端字体已不走 24h 缓存（`website/_headers`），但重建后仍要重新出站点/镜像 |
| 新增界面找不到客户端 UI 图 | `assets/ui` 已删除；全部用 `src/ui/theme.lua` 自绘，玩法美术在 `assets/fx` |
| 关卡列表把 `level1` 排到最后 | 排序用 `stages.lua` 的 `order`，不是 client id |
| GUI 截图/启动异常 | 沙箱内 Metal 会偶发白屏；GUI 操作在沙箱外跑 |

## 验收清单

1. 改动相关测试全绿；网络/渲染改动跑 `make test test-http test-ws test-tls test-hub test-web`，
   交付前跑 `make verify`。
2. 新增/修改的行为有对应用例；bug 修复的用例能在旧代码上复现。
3. 文档同步：路径、命令、协议、目录变动当次提交内更新 `docs/` 与 README。
4. `git status` 只包含预期文件；生成物未入库；本次 `tmp/agent-*` 与临时容器已实机确认清理。
5. 提交信息符合 `type(scope): 摘要`，一次提交只做一件事。
