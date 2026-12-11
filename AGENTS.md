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
make engine            # 编引擎 + extlua sample（已无本地补丁）
make data assets rigs  # 配表/图集/音频/骨骼，产物在 gen/ 与 build/（不入库）
make lsocket tls       # 网络 C 模块 → build/lib/
```

> **Python 需要 Pillow**：`make assets` / 立绘类脚本要 `import PIL`。Makefile 会自动挑一个
> 能 `import PIL` 的解释器（含 `/usr/bin/python3`），挑不到时退回 `python3` 并报错，
> 可用 `PYTHON=... make assets` 覆盖。

> **默认按全量清单打包**：`make assets` / `make rigs` 用 `tools/manifest/rig_entities.full.json`
> （453 植物 / 102 僵尸 = 555 套，覆盖 297 关实体闭包的 92%，约 25~29 页 ≈ 400~464MB 常驻显存）。
> 只想要 M1 那五个小样时 `make data assets rigs ASSETS_MINIMAL=1`——构建快、产物小，
> 但卡面会留白、场上一大批植物没有外观（见「已知坑」）。

## 常用命令

| 命令 | 用途 |
| --- | --- |
| `make web-ext` | wasm side module（骨骼镜像材质 + netjs 网桥）→ `bin/wasm/pvzmat.wasm`；需 emsdk 在 PATH |
| `tools/run_web.sh` | Web(wasm) 一键：构建镜像 + 起容器 → http://localhost:8090（`--no-build` 跳过构建，`--detach` 后台） |
| `make test` | 纯 Lua 逻辑/JSON（无 IO），最快的回归（含帧同步与 IZ 基准通关率 ） |
| `make test-match` | 联机：房间服协议（Python）+ 双 Lua 客户端真对打 300 帧 |
| `make verify` | 一键门禁：`test` + `verify-levels` + `audit-content` + `audit-assets` + `audit-visuals` + `audit-atlas` + `audit-rigs` + `test-match` |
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
patches/   对上游的本地补丁（当前为空：pin 已含 #127 的 spritemgr 修复）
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
  `patches/*/README.md`，保持 `make engine` 可重放。
- 不要 `git submodule update --force`：`3rd/soluna` 工作区现在应当干净（本地补丁已随
  `aad3079` 上游化并删除，当前 pin 是 `899cca4`）。若 `git status` 显示它 `modified
  content`，说明有人在 submodule 里手改了引擎——先查清再说，不要当成预期状态。
- 不要提交 `.shots/`、`gen/`、`build/`、私钥、token。
- 不要改动 `tests/` 里的断言来「让测试过」；先确认是实现错了还是语义变了。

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
| `make engine` 卡在 submodule / host key | 用 `GIT_CONFIG_GLOBAL=/dev/null` 初始化 submodule |
| macOS 上 sokol-shdc 被 kill | 未签名二进制被 AMFI 杀；临时 `cp bin/sokol-tools-bin/bin/osx/sokol-shdc bin/.../osx_arm64/` |
| 图集 sprite 出现贴边的 1px 暗线/直角（只在植物身上，空草坪同 y 没有） | 内容贴着 sprite 矩形边，最外圈片元越界取到空白。保持 `tools/atlas_plan.py` 的 `PAD = 0`（引擎给每个 sprite 顶/左留 1px 的行为随 pin 一起来）且 `PAD_COPY = False`；**不要开 `PAD_COPY`**，复制边缘会把描边沿矩形拉直成可见的框 |
| 画面卡在某一帧、无 ERROR 日志 | 上游 #128 的味道（同帧多次 `load_sprites` 丢掉前一批页）：pin 已含修复 `f5b0ece`，本项目已改为启动时一次载入三包；若回退到 `cf34d9f` 及更早版本，需恢复“一帧一包、下一帧才用”（[docs/issue-image-upload-slot.md](docs/issue-image-upload-slot.md)） |
| 第二个包起 `load_sprites` 抛 `is out of dst` | 上游 `76ebe61` 的 `gen_rect_uv` 坐标污染（与 #128 无关），已由上游 `aad3079` 修好；pin 低于 `aad3079` 就会复现（历史上靠本地补丁绕，现已删除） |
| 显存暴涨 | 图集总量在构建期定死，看 `build/atlas/budget.json` 与 `make atlas-report`；不要恢复“每实体一个 .dl” |
| `make rigs` 报 `anim-rigs/Xxx.json` 不存在 | 清单里的文件名要和 `assets/anim-rigs/*.json` 对齐（全量清单用 `<Key>.json` 命名）；从网页版工作区刷新快照走 `make assets-full ASSET_SRC=../public/assets` |
| `make audit-assets` 报「闭包外文件」/「指纹不一致」 | 前者是 `assets/` 里进了没被构建引用的素材：`make assets-prune` 看清单，确认无用后 `--write`；后者是素材或 `rig_entities.full.json` 变了：`make assets-update` 重写 lock（两者都要再跑一次 `make verify`） |
| 素材升级后页面/图集大小没变 | 检查是否跑了 `make assets rigs`（默认全量口径，见「首次准备」），以及 `assets.lock.json` 是否已 `make assets-update` |
| 实体在关卡里隐形 | 骨架清单里没有 rig 的纯数据融合体（当前 49 个，`make test` 会打印覆盖率与名单）；`src/view/actors.lua` 会退到卡面立绘做静态兜底，仍完全看不见才是真缺美术；补 `tools/manifest/aliases.json` 或等美术 |
| 卡面只有文字、立绘区空白 | 卡面立绘来自 portrait（`assets/portraits/client/`），缺立绘的实体（如 `PeaPuff` / `LilyPad`）由 `Hud:card_visual` 用骨架 idle 首帧兜底；两者都没有才会空。小清单构建（`ASSETS_MINIMAL=1`）会出现大片空白，正常 |
| 关卡 `prePlant` 落到草坪外 | 客户端编辑器允许；`level1288` 在 Day 摆了第 6 行，validate 只告警，构建关卡时按场景行列裁剪 |
| IZ 关窗口内白屏/报错 `mower` | IZ 没有割草机（`world.mowers = {}`），读取前必须判空；已修，回归用例在 `tests/modes.lua` |
| IZ 关打不过 | 客户端关卡按它自己的「推荐难度」调的，本作没复制那套系数；状态与基准通关率见 [docs/iz-balance.md](docs/iz-balance.md) |
| 卡牌「冷却中」导致自动打法种不下第二棵同类植物 | 冷却按 kind 共享（与客户端一致）；写测试/脚本要换植物种类或等 CD |
| 关卡实体数对不上 312/114 | 实体闭包含 `prePlant`/`izPlants`，实际是 482 植物 / 121 僵尸；只按卡池做会漏约 170 个植物 |
| 骨骼镜像缺缩放 | `clibs/pvzmat` 没编或 `main.game` 缺 `extlua_preload : pvzmat`；native 用 `make pvzmat`，wasm 用 `make web-ext` 产出 `bin/wasm/pvzmat.wasm` |
| `Can't load extlua pvzmat`（Web） | 没跑 `make web-ext`，或 `main.ts` 的 `cpath=/bin/wasm/?.wasm` 与 prepare-runtime 的清单不一致；side module 同时注册材质与 `soluna.netjs` |
| `git status` 显示 `3rd/soluna (modified content)` | **不应出现**：本地补丁已上游化删除，出现即说明 submodule 工作区被手改过，先查清再动 |
| Web 端 `soluna.netjs` 缺失 | 没跑 `make web-ext`（side module 里的 EM_JS 桥）；不要改回 `--js-library`：pthread 下主线程与 Lua worker 的 JS 实例不共享数组 |
| GUI 截图/启动异常 | 沙箱内 Metal 会偶发白屏；GUI 相关操作要在沙箱外跑 |

## 验收清单

1. 改动相关测试全绿；网络/渲染改动跑全量 `make test test-http test-ws test-tls test-hub test-web`，交付前跑 `make verify`。
2. 新增/修改的行为有对应用例；bug 修复的用例能在旧代码上复现。
3. 文档同步：路径、命令、协议、目录变动当次提交内更新 `docs/` 与 README。
4. `git status` 只包含预期文件；生成物与本地产物未入库。
5. 提交信息符合 `type(scope): 摘要`，一次提交只做一件事。
