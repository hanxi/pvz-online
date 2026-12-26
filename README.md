# PVZ · Soluna Lua 版

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask，Lua 5.5）的
植物大战僵尸复刻。单线程渲染循环，战斗逻辑固定 60Hz，网络层自研。
- [黏土果园试玩关](docs/clay.md) 使用 `make clay` 构建，覆盖 702 个角色的双向美术和 20 个场景。冒险、精选挑战、图鉴和旅行共用分件骨架与卡面。需要 ImageMagick。Web 发布镜像由 `make clay-assets` 生成资源。用 `make test-render` 检查分件、方向层和默认骨架。

- 原创美术试用包 [灯阵与飞蛾](docs/lantern.md) 支持横竖版。运行 `make lantern` 构建，常规 `make assets rigs` 会切回原素材。

- 引擎固定在原版 Soluna `c7b9100`，已包含 Android 支持与 SDF 文字颜色修复，无本地补丁。
  Android 接入见 [原生构建](platform/android/README.md)，补丁退役见 [历史说明](patches/soluna/README.md)。骨骼贴图和 UI 圆角各有一个外部材质 ID，
  `main.game` 用 `high_dpi : true` 开启超采样。
- 素材自包含：629 套骨架、7475 张部件贴图、549 张立绘、19 张场景背景，干净克隆即可构建。
- 文档入口：[AGENTS.md](AGENTS.md)（操作约定）、[docs/conventions.md](docs/conventions.md)（规范）、
  [docs/mechanics-status.md](docs/mechanics-status.md)（机制落地清单与缺口）、
  [图鉴数据](docs/almanac/README.md)（单位、配方、关卡索引和来源对照）、
  [精选挑战](docs/featured-challenges.md)（练习关卡和图鉴跳转清单）、
  [融合版 4.1 玩法规则](docs/fusion-4.1-rules.md)（APK 取证、逐关排查和实体索引）、
  [融合版 4.1 数值](docs/fusion-4.1-numbers.md)（生效公式、模拟器记录和逐关标量 ）、
  [融合版 4.1 诸神：进化](docs/fusion-4.1-god-evolution.md)（旅行挑战、词条、结算与跨局解锁 ）、
  [docs/engine-notes.md](docs/engine-notes.md)（引擎约束）、
  [docs/asset-streaming.md](docs/asset-streaming.md)（Web 资源分层）、
  [docs/issue-ui-antialias.md](docs/issue-ui-antialias.md)（圆角锯齿：SDF 与 SSAA），
  [docs/network.md](docs/network.md)（网络层）。

## Nightly 下载与在线试玩

每天自动构建并部署官网和在线试玩。Windows、macOS、Linux、原生 Android 与离线 Web
都可在 [Nightly 预发布](https://github.com/hanxi/pvz-online/releases/tag/nightly) 下载。
在 GitHub Actions 手动运行 **Nightly**，会构建所有平台、更新预发布并部署官网和在线试玩。
平台要求、启动方式和部署配置见 [官网与 Nightly 发布](website/README.md)。

## 快速开始

```sh
./tools/setup_dev.sh   # 首次：submodule + Python 依赖 + 引擎 + 资源 + 网络模块
./run.sh               # 主菜单 → 冒险模式，或从精选挑战选择练习关
```

Windows 上直接运行仓库根目录的 `play.cmd`：它优先用本地构建
`3rd/soluna/bin/windows/release/soluna.exe`（也兼容 Nightly 的 MSVC 目录和便携包布局），
自动设好 `pvzmat.dll` 的查找路径。`PVZ_*` 调试环境变量与命令行参数照常传入。

初始化脚本兼容 Linux / macOS，幂等；Python 依赖（Pillow、numpy、fonttools）
缺失时会自动 `pip install`，不想自动装时加 `--no-install`。
Linux native 构建需要 glibc ≥ 2.38；更老的发行版（如 Ubuntu 22.04）用
`--skip-engine` 只初始化资源，或直接走 Docker（Web 版与无头测试，见下文）。

子模块下载中断后可重跑 `make setup`。如果子模块目录只剩 `.git` 且索引缺失，
脚本会从当前提交恢复文件。若提示“缺少 Git 索引”，请先检查并备份提示路径下的本地文件。

手动等价命令：

```sh
make setup && make engine
make data assets rigs   # 默认全量清单；ASSETS_MINIMAL=1 用最小清单
make lsocket tls
```

> 手动构建时 Python 需要 Pillow、numpy、fonttools；Makefile 会自动挑一个能
> `import PIL, numpy` 的解释器，可用 `PYTHON=...` 覆盖。

> 默认全量清单：631 个实体（516 植物 / 113 僵尸 / 2 道具），覆盖 297 关实体闭包的 95%，
> 21 个包 / 23 页 ≈ 368MB 常驻显存。只要最小清单时用
> `make data assets rigs ASSETS_MINIMAL=1`，产物小，但大量实体没有外观。
>
> 宿主测试不需要另装 Lua：`make test` / `test-match` 会从
> `3rd/soluna/3rd/lua` 编出 `build/bin/lua`（5.5.1，与引擎一致）。

## Web 版（Docker）

整条链（emcc → 配表/图集 → vite → nginx）都在镜像里，本机不需要 emcc / node / Pillow：

```sh
make setup                                # 构建上下文要带 3rd/
tools/run_web.sh                          # 构建 + 启动 → http://localhost:8090
```

常用参数：`--detach` 后台、`--no-build` 跳过构建、`--port 8080` 换端口、
`--dockerhub docker.io` 海外直连。重跑会先停掉同名容器和占着目标端口的本项目容器
（`pvz-web-run` / `pvz-web-dev`），端口固定不漂移；端口被别的进程占着时打印占用者后退出。
镜像分 `toolchain / runtime / side / resources / site / nginx`
六段，改 `src/` 只重跑 site，改 `assets/`、`data/` 才重跑资源管线；另有 `dev`
阶段给测试容器（见下节）。

开发模式不重建镜像，把工作区的 `src/`、`gen/`、`build/atlas`、`build/audio`、`assets/audio`、
`main.game` 挂进容器，改完刷浏览器即可：

```sh
make web-dev
make web-dev WEB_ARGS="--watch"   # 新增/删除文件时自动重算清单
```

站点壳（`platform/web/src/*.ts`、`index.html`）来自镜像，改壳要正常构建一次。
浏览器需要 WebGPU 与 `crossOriginIsolated`（pthread + SharedArrayBuffer），
`docker/nginx.conf` 已带 COOP/COEP。

Web 端的存档：Lua 的 `io` 只落在 MEMFS（刷新即失），所以站点壳把 `save.json`
镜像到浏览器 `localStorage`（`platform/web/src/save.ts`）：启动前先灌回 MEMFS，Lua 每次落盘
后按 `[SAVE-OK]` 标记回写，`pagehide` / 切后台再兜底刷一次。清浏览器站点数据等于删档。

Web 首屏只等字体、配表和运行时代码。后台预取卡面、菜单音频和选关列表首关的素材，
其它图集和 BGM 随场景和选曲请求。普通刷新重新读取试玩页和游戏清单，正式构建中带内容哈希的资源可继续使用缓存。
`?pvz_stream=0` 退回全量；native 默认全量。详见 [docs/asset-streaming.md](docs/asset-streaming.md)。

Web 侧 query 会转成 `PVZ_*` 环境变量；另有站点壳参数：

| 参数 | 作用 |
| --- | --- |
| `?pvz_stream=0` | 单层清单，所有文件进首屏 |
| `?pvz_ss=1` / `?pvz_ss=N` | 回退 1× / 指定超采样倍数（默认把 devicePixelRatio 抬到至少 2，封顶 3；`=0` 只是不覆盖 dpr） |
| `?pvz_rotate=1` / `0` | 强制显示 / 关闭显示方向提示层（不覆盖设置中的模式） |

官网在 `/`，线上试玩在 `/play/`。本地游戏容器仍从 `/` 启动。
官网部署复用 Nightly 的 Web 静态产物，见 [website/README.md](website/README.md)。

## 无头开发 / 测试（Docker）

本机装不了 native 工具链（Linux glibc < 2.38、macOS 不想装一堆 brew 开发包）时，
用一段固定的 Ubuntu 24.04 容器跑测试与 Web 开发：

```sh
make dev-build              # 首次：构建 dev 工具镜像（只到 Dockerfile 的 dev 阶段）
make dev-test               # 容器内 make test（缺 gen/data 时先 make data）
make dev-verify             # 容器内 make verify（首次自动补 data assets rigs）
make dev-make ARGS=test-tls # 任意 make 目标
make dev-shell              # 进容器（仓库挂在 /src）
tools/dev.sh web            # 等价 tools/run_web.sh --dev：改完存盘刷浏览器
```

容器只提供工具链，不替代 native 运行（没有 Metal/GLX）：玩本体仍用 `./run.sh`。
仓库以宿主 uid/gid 读写挂载，`build/bin`、`build/lib/test` 用 tmpfs 覆盖，
所以 macOS 的 Mach-O 与容器里的 Linux 产物不会互相污染；
`make dev-clean` / `make dev-down` 清理镜像与残留容器。

需要核对融合版 4.1 的原版表现时，Linux x86_64 上可复用开发镜像运行
`tools/run_apk_avd.sh`。它从 `tmp/pvz4.1.apk` 安装到临时 Android 11 模拟器，
ADB 在容器里运行。所需空间、截图命令与实测限制见 [Docker 模拟器复查](docs/fusion-4.1-numbers.md#docker-模拟器复查)。

## 已实现

- **冒险模式**共 45 关，从主菜单可接续进度。新档可带豌豆射手和向日葵，最多选 10 张卡，副卡按两倍价格结算，主副卡各自冷却。
  天降阳光直接飞入阳光栏。植物产出和阳光豌豆掉落的阳光先抛落，再飞入阳光栏，抵达后即可使用。
  普通阳光按 50000 余额上限入账。向日葵、双子向日葵、阳光坚果、豌豆向日葵和两种阳光菇随机等待 4–7 秒启动首轮产出，发亮半秒后出光。
  第 1 关带齐豌豆射手和向日葵时可练习融合，获得三张一次性豌豆卡并叠种机枪射手。
  第 10–12 关使用夜晚草坪和预算波次，末旗从尚存的墓碑额外出怪。第 10 关首周目自动演示小喷菇密植和阳光菇融合。第 11 关解锁魅惑菇和墓碑吞噬者，第 12 关解锁肥料，第 13 关开始可从草坪左上方拾取自然生成的肥料袋。
  第 13–15 关首周目各 20 波，第 13 关先练习用肥料升级和治疗，第 15 关先打完冻结演示。第 14、15 关依次解锁寒冰菇和毁灭菇。
  第 16–18 关首周目各 30 波，开场提示期间可继续种植，末旗僵尸从墓碑出土后才参与战斗。三关依次解锁僵尸盲盒、忧郁菇、睡莲。
  第 19–21 关进入泳池，首周目分别为 10、10、20 波，按水陆路线分配僵尸，依次解锁窝瓜、三线射手和缠绕水草。
  第 22–24 关首周目分别为 20、30、30 波，加入机械海豚和雪橇车。第 22、24 关先演示水草弹和红温，三关依次解锁火爆辣椒、地刺和火炬树桩。
  第 25–27 关首周目各 40 波。第 25 关解锁地刺王，第 26 关开场提示地刺王的升级条件，第 27 关直接进入传送带战斗，通关解锁海蘑菇。
  第 28–30 关进入雾夜泳池，首周目分别为 10、10、20 波。第 28 关提示阳光海蘑菇，第 30 关先演示光照。通关依次解锁路灯花、仙人掌和锤子，已解锁的锤子可在重玩时使用。
  第 31–33 关首周目分别为 20、30、30 波，依次解锁三叶草、杨桃和南瓜。第 31 关提示木锤用法，第 32、33 关分别加入飞艇和矿工僵尸。
  第 34–36 关首周目各 40 波，后续周目各 50 波，依次解锁磁力菇、猫尾草和卷心菜投手。第 35 关介绍磁力连线，第 36 关使用四秒一张的雾夜传送带。
  第 37–39 关进入屋顶，首周目分别为 10、10、20 波。地面植物由花盆承托。通关依次解锁花盆、玉米投手和大蒜。
  第 40–42 关首周目分别为 20、30、30 波，依次解锁叶子保护伞、金盏花和西瓜投手。第 41 关可用坚果保护伞挡住机械保龄球和冰火球，也可用卷心菜保护伞接力投掷物。第 42 关首次入场有金咖啡豆教程。金盏花和钱币花盆出币前发亮，钱币抛落后自动飞入栏位。两张金盏花可叠种成双子，每轮产两枚钱币。
  第 43–45 关为四旗屋顶战，依次引入巨人、爆破投篮车与机械巨人。第 43 关解锁玉米加农炮，第 45 关使用三秒一张的传送带，通关解锁六种植物。
  三个传送带关在战斗开始时发出首张卡，带上最多保留 13 张。取走卡片后恢复发卡计时。
  胜利后点击「领取并继续」保存进度，终关领奖后接续下一周目的第 1 关。后续周目的普通关默认锁定戴夫按上一关地形抽出的七张基础植物主卡，可在设置中关闭。传送带关直接入场。
  [战前选卡与解锁规则](docs/fusion-4.1-rules.md#战前选卡与植物解锁)
- **精选挑战**公开 8 个植物挑战和 4 个「我是僵尸」关，每关标明练习目标。图鉴仍可进入与条目对应的关卡，试用后回到原条目。 [精选挑战](docs/featured-challenges.md)
- **297 关配表**：植物挑战 205 关 + 自定义我是僵尸 92 关。关卡数据来自客户端 TextAsset，
  `data/client/stages.json` 的 `maxWave / theSun / prePlant / usePlant / zombiesToAppear /
  izPlants / zombietTypes` 已与 APK 原文核对。这批关卡资源提供出怪候选池，
  普通配方关按难度 2 的预算生成出怪名单。 [融合版 4.1 波次与难度](docs/fusion-4.1-rules.md#3-波次难度与出怪)
- **关卡运行时**：`src/modes/build.lua` 从关卡明细读取僵尸候选、首波、波间、倍率、初始阳光
  和预置。Explore 波次缺省时采用首波 15 秒、波间 30 秒，并按当前波血量缩短倒计时。42 个传送带关保留源卡池的重复条目。
  IZ 支持红线落点、逐口扣脑子血量与按枚掉落阳光。 [IZ 玩法与基准](docs/iz-balance.md)
- **战斗表现**：左右扫场入场 + 准备/安放/开战大字；种植无入土动画，满尺寸落位并喷崩土粒子；
  选卡后骨架首帧跟随光标；枪口火光、命中与爆炸特效；陆路割草机（`LawnMower` 骨架，拉绳启动→行驶）、
  水路泳池清洁车（`PoolCleaner` 骨架，水里按 APK 的 SpriteMask 只露漏斗/吸管/水面船体）、三层太阳。
  入场可用 `PVZ_SKIP_INTRO=1` 跳过。
- **场景几何**：20 个场景（19 张背景；5~7 行、泳池水格、屋顶斜坡），
  `src/core/scenes.lua` + `src/core/board.lua` 提供网格与落点。
- **数值层**：`src/battle/units.lua` 从 `gen/data/units.lua` 投影 484 植物 / 121 僵尸，包含配方关闭包与新增的冒险融合植物，
  按 archetype（producer / shooter / instant / wall / platform / support）分派。
- **主菜单**显示下一关的场景预览和冒险进度。精选挑战页可单独选关，也可重玩上次的挑战或图鉴练习。
- **界面**使用轻扁平植物风，保留绿色草坪棋盘背景，按钮和卡片改用细描边、小圆角。
  设置中选择横版/竖版并保存；首页、设置、选关、选卡、图鉴、商店、花园、成就、
  旅行、诸神选项/图鉴及联机页使用独立竖版布局，列表支持滚动，底部操作固定。
  设置中的「试玩草坪」进入五路十格纵向战斗原型，僵尸上进下攻、卡牌在底部。
  竖版战斗覆盖全部模式（普通 / 传送带 / 我是僵尸 / 诸神 / 冒险 / 联机）：卡牌在底部最多两排
  并可横向滑动，暂停、结算、关卡提示与诸神奖励都有竖版弹窗；同一套逻辑命令在横竖版下
  得到同一个世界结果（回归在 `tests/portrait_parity.lua`、`tests/portrait_overlay.lua`）。
  交互是点卡选中、点格种植：落点预览跟着手指走，松手落在哪一格就按哪一格确认，
  拖回底部卡牌栏（取消区）松手则取消；卡牌栏横向滑动与拖放用 30 设计像素阈值区分
  （回归在 `tests/display.lua`）。
  方向匹配美术（植物朝上、僵尸朝下）走现有图集与流式分包链：源图在 `assets/fx/facing/`，
  映射在 `src/data/facing.lua`（已登记 103 条映射 / 102 张方向图，方向图跟实体自己的包走），
  竖版绘制在 `src/view/actors.lua` 按同一套落点口径（密植、腾空、亮度）替换外观；
  缺方向图的实体仍是侧视骨架占位，`Actors.facing_placeholder` 会标出来，
  僵尸掉防具/道具、掉臂、死亡时退回骨架以保留状态信息。
  方向图只覆盖已登记的实体，全量植物/僵尸的方向美术仍未补齐，因此竖版仍不是「全量完成」。
  联机页提供屏上房间码键盘；设置可用左右键切换模式，主菜单数字 1–7 打开次级入口。
- **超宽屏**下菜单背景延伸到整个窗口，横版战斗两侧铺上压暗的场景美术，网格沿用居中的 1920×1080 布局。
- **元游戏**：金币（首次通关 +20、重复 +5、IZ 首次 +30，成就另有奖励）；
  图鉴可按植物/僵尸、类型和能力筛选，查看战斗数值、解锁、融合资料和试用关卡。商店用金币买肥料/除草剂/唱片，
  禅境花园浇水/施肥/除草/收获，8 条成就手动领取。状态全部落 `save.json`（v2，旧档自动升级）。
- **设置**：中英即时切换、音乐/音效音量、静音、横版/竖版；设置落入 `save.json`。
  战斗暂停面板可打开设置，返回原战斗保持暂停，不重开关卡。
  设置页底部「存档」行可以清除进度（通关记录/金币/成就/统计），语言、音量和显示模式保留。
- **字体**：中英共用一组带拉丁字形的系统 CJK 候选；找不到时回退
  `build/fonts/NotoSansSC-Regular.ttf`（由完整 Noto 源字体按文案裁剪，约 0.7MB）。
  新增/修改文案后必须重跑 `make font`，`make audit-font` 会比对产物与当前文案并在缺字时失败。
- **音频**：菜单/选关一首，战斗按场景切曲，末波切 boss，大波警报；music / sfx 两条 bus。
- **我是僵尸**：花阳光放僵尸、每道一个脑子、啃植物掉阳光、清空脑子获胜。
- **诸神：进化**：从「旅行」→「旅行挑战」进入（独立关卡「诸神进化：炼狱」）。
  包含难度与挑战进程、开局选卡、波次奖励窗与品质/保底/刷新、植物升级与站位
  招募、专家邀请、护盾/保护/复活、力量/速度/弹道/质变/诅咒等植物专属词条、
  业火与木桩战术、诸神币结算与图鉴跨局解锁、无尽换位面。规则与取证见
  [融合版 4.1 诸神：进化](docs/fusion-4.1-god-evolution.md)。
- **骨骼动画**：仓库自带 629 套骨架；运行时按流式包读 `gen/rigs/tier_<包>.lua`，
  逐实体骨架只给离线工具用。

## 调试接口

| 环境变量 | 作用 |
| --- | --- |
| `PVZ_DEBUG=1` | 每 0.25s 输出一行 `[STATE]`（阳光/植物/僵尸/波次/胜负/cpu） |
| `PVZ_AUTOPLAY=1` | 自动打：普通关按卡池贪心种植，IZ 关按红线投放 |
| `PVZ_SKIP_INTRO=1` | 跳过入场（自动打法默认也跳过） |
| `PVZ_TIME_SCALE=N` | 逻辑时间加速 N 倍（1..8） |
| `PVZ_DIFFICULTY=5` | 本地波次调试，采用难度 5 的基础预算及末波增援。单人冒险和配方关可用，[触发条件与当前覆盖范围](docs/fusion-4.1-runtime.md#难度-5-的末波增援) |
| `PVZ_SCENE=battle` + `PVZ_STAGE=1018` | 跳过菜单并直进指定关 |
| `PVZ_DEBUG_WS=ws://127.0.0.1:9527` | 连调试 hub，上报 state、接收 cmd |
| `PVZ_FRAME_TRACE=1` | 逐帧打点，定位卡在第几帧 |
| `PVZ_ATLAS_TRACE=1` / `PVZ_ATLAS_ONLY=<包>` | 打印每包载入耗时 / 只载一个包 |
| `PVZ_STREAM=0` / `1` | 强制关闭 / 打开边玩边下 |
| `PVZ_STREAM_TIMEOUT=N` | 进场景前等资源的超时秒数（默认 60） |
| `PVZ_STREAM_STRIKES=N` | 连续超时几次才全局降级（默认 2） |
| `PVZ_STREAM_STRICT=1` | 永不降级 |
| `PVZ_LEGACY_BATTLE=1` | 绕过 Host 直接改 World（仅排查） |
| `PVZ_FRAME_MS=N` / `PVZ_PERF=1` | 限制帧间隔 / 输出性能摘要 |
| `PVZ_UI_SDF=0` | 圆角矩形退回逐行横条（band）路径（native） |
| `PVZ_UI_TRACE=1` | 启动时打一行 `[UI] round_rect path = sdf/band`（native） |

Web 端只有站点壳自己处理的 `?pvz_ss=`、`?pvz_stream=` 生效；其余 `PVZ_*` 经 `Module.ENV`
注入，当前 wasm 构建没有 emcc 的 `-s ENV`，**只对 native 生效**（见
[docs/asset-streaming.md](docs/asset-streaming.md)）。

## 测试与门禁

```sh
make test          # 纯 Lua 逻辑/JSON（内容一致性、IZ 构建、帧同步、UI 几何、音频重试）
make verify-levels # 297 关各跑 1800 tick
make verify        # 字体/内容/素材/视觉/图集/显存/流式/骨架审计 + test + verify-levels + test-match
```

网络各层：`make test-http` / `test-ws` / `test-tls` / `test-hub` / `test-web`。
窗口内验收：`make autotest`（默认 1018，读 `[STATE]` 断言里程碑），
`make perf` 读帧时间。注意 `make test-tls` 首次会编 mbedTLS。

## 联机合作

入口在菜单「联机对战」：输入 4 位房间码后连 `PVZ_MATCH_WS`（优先）或
`save.settings.match_url`，默认 `ws://127.0.0.1:9600`；两人同房间即开局，
seed/关卡/槽位/延迟由房间服下发。战斗中缺对端输入会显示「等待对端」，
断线或对端离开会关闭连接并回联机页。

输入统一走 `src/battle/host.lua`：单机是 loopback，联机是同一份输入包两端各自应用，
每 30 帧比 `World:hash()`。

| 模块 | 职责 |
| --- | --- |
| `src/net/lockstep.lua` | 输入延迟环：submit / flush / receive / ready / take / check |
| `src/battle/host.lua` | 命令→World 唯一入口、合作半场校验、录制/回放、哈希 |
| `src/net/match.lua` | 房间服适配层：welcome / start / input / hash / desync / peer_left |
| `src/scenes/match.lua` | 联机页：房间码输入、连接状态机、start 后带 Match 进战斗 |
| `tools/match_server.py` | WS 房间服：房间码、满 2 人开局、转发、desync 广播 |

```sh
make test-match    # 房间服协议 + 双 Lua 客户端对打 300 帧
```

## 内容真值层

`make data` 生成（`tools/gen_data.py` 写出，不要手改）：

| 文件 | 内容 |
| --- | --- |
| `gen/data/stages.lua` | 297 关元数据（选关页只需要这些） |
| `gen/data/stage_units.lua` | 每关卡池、预置、出怪池、IZ 字段、tips（按 id 懒查） |
| `gen/data/units.lua` | 482 植物 + 121 僵尸的数值与美术可用性 |
| `gen/data/scenes.lua` | 20 个场景的行列、水路、网格几何 |

实体闭包 = `usePlant ∪ prePlant ∪ izPlants` 与 `zombiesToAppear ∪ izZombies`；
只按卡池会得到 312 / 114，漏掉约 170 个植物。运行时统一走 `src/data/catalog.lua`，
一致性由 `src/data/validate.lua` + `tests/content.lua` 把关。

客户端 `prePlant` / `izPlants` 是 0-based，生成时 +1；`level1288` 在 Day 摆了第 6 行，
validate 只告警，构建时按场景裁剪。

```sh
make audit-content   # 297 / 205 / 92 / 482 / 121 / 20 场景
make parity          # 关卡台账 → docs/parity-levels.md
make units           # 实体台账 → docs/units-ledger.md
make audit-visuals   # src 里彩色 quad 占位计数（基线只减不增）
```

## 图集与流式资源

图集按缩放后的内容尺寸打包，保留原始 pivot。Soluna `f43453b` 修复了空白图集页的
初始化，消除了残留像素引起的矩形暗边。详见[原因和复测步骤](docs/issue-texquad-uv-bleed.md)。

图集不能卸载：页只增不减，`load_sprites` 会重排并整页重传最后一页，所以资源在构建期按
「装载时机」分包（机制与各类资源口径见 [docs/engine-notes.md](docs/engine-notes.md) 第 5 节）：

| 包 | 内容 |
| --- | --- |
| `cards` | 卡面立绘（550 项，约 16.5MB） |
| `battle_00` | 场景背景 + 弹道/粒子/阳光/割草机与清洁车（含骨架聚合表）+ 首用部件（约 12.6MB） |
| `battle_01..17` | 其余部件，按 297 关播放序首次使用切包 |

`make assets`（`tools/atlas_plan.py`）负责装箱与分辨率裁剪：骨骼部件按屏上占比裁，
场景背景 1400、卡面 160；同一 `sid` 跨实体只存一份。UI 全部由 `src/ui/theme.lua` 自绘，
不占图集。产物：`build/atlas/*`、`gen/data/atlas.lua`、`gen/data/stream.lua`、
`build/stream_plan.json`、`build/atlas/parts_plan.json`。

```sh
make font                     # 完整 Noto 源字体 → build/fonts（新增文案后重跑）
make audit-font               # 字库没覆盖当前文案（加了字但没重跑 font）就失败
make atlas-report             # 页数/显存估算
make audit-atlas              # 显存超过 AUDIT_VRAM_MB（默认 512）失败
make audit-stream             # 包文件齐全、297 关实体都有包、两份口径一致
make assets STREAM_MODE=all   # 启动全量
make assets INITIAL_LEVELS=N  # 前 N 关用到的包标 initial（手机小包）
make stream-packs PACK=full|small
```

全量产物：21 个包、23 页、约 368MB 常驻显存；延迟层约 73 个文件、约 103MB。
逐实体骨架（`gen/rigs/<Key>.lua`）只给离线工具，运行时读 19 个 `tier_<包>.lua`。
卡面缺立绘时由 `Hud:card_visual` 用骨架 idle 首帧兜底；场上缺骨架时由
`src/view/actors.lua` 退到立绘静态绘制。

## 目录

```
src/core     时钟、网格、场景几何（纯逻辑）
src/data     生成物访问层与校验
src/battle   世界、数值表、Host（纯逻辑，可无头测试）
src/modes    关卡构建
src/view     骨骼、实体外观、画布、精灵、太阳
src/ui       HUD、按钮、文本、滑条、主题、i18n
src/net      socket / HTTP / WS / TLS 适配、lockstep、match
src/scenes   主菜单、选关、战斗、设置、图鉴、商店、花园、成就、联机
src/boot     字体、流式资源门控、帧保护
src/audio    音乐 / 音效
src/material perspective_quad / sdf_rrect 外部材质
clibs        tls / lsocket / netjs / pvzmat
3rd          soluna / lsocket / mbedtls / jsonlua（submodule）
patches      对上游的本地补丁
website      wasm 站点壳
assets data  素材与配表快照
gen build    生成物（不入库）
tools        生成、打包、审计脚本
docs         规范、引擎约束、网络、流式、台账
```

## 引擎约束与本地补丁

soluna 的变换是「定点 + 相似变换」：`batch:add` 只有平移，`layer` 只有单标量缩放，
不能水平镜像。工程内用 layer 包裹、非均匀缩放取均值；镜像走 extlua 的
`perspective_quad` 材质（`clibs/pvzmat`，见 [docs/engine-notes.md](docs/engine-notes.md)）。

UI 圆角走独立的 `sdf_rrect` 材质，由 Soluna 按材质 ID 分批。

超采样不需要补丁：`main.game` 的 `high_dpi : true` + 站点壳抬 `devicePixelRatio`
（`?pvz_ss=1` 回退到 1×）。圆角的平滑由 `clibs/pvzmat` 里的片元 SDF 负责，
不依赖超采样；`PVZ_UI_SDF=0` 可退回逐行横条。

ogg 解码自 soluna `e4a9430` 起由引擎自带（stb_vorbis 编成独立目标），不需要本地补丁；
pin 低于该提交时 `.ogg` 会报 Invalid file。

历史补丁见 [patches/soluna/README.md](patches/soluna/README.md)。

## 素材快照

`assets/` 只放构建真正引用的文件，原始解包源在仓外。口径见 `assets/SOURCE.json`：

| 目录 | 闭包 |
| --- | --- |
| `anim-rigs` | 629 套骨架（含 55 套诸神：进化按 APK prefab 补导） |
| `anim-parts` | 7475 张部件贴图 + `index.json` |
| `portraits/client` | cards 包会打的 549 张立绘（其中 11 张取自 `portraits/wiki`：APK 里没有这些实体的贴图） |
| `backgrounds/client` | 19 张场景背景 |
| `fx` / `audio` / `fonts` / `tls` | 玩法美术、音频、字体源、CA |

```sh
make audit-assets     # 闭包外文件必须为 0，且与 assets.lock.json 指纹一致
make assets-prune     # 列出冗余
make assets-update    # 素材变动后重写 assets.lock.json
```

关卡 id 与 APK 美术名存在系统性拼写差异（`BloverPumpkin`、`LanternMagnet`、
`SquashPumpkin`、`PiackaxeStar`、`ProtalPea` 等）；导出骨架时按 `tools/import_apk_rigs.py` 的
`ANIMATED` / `REST_ONLY` 表取 prefab 名，**骨架文件仍以关卡 id 命名**。

```sh
pip3 install "UnityPy==1.10.18"
python3 tools/import_apk_rigs.py --self-check   # 用 PeashooterPrefab 重导，和仓内骨架逐字段比对
python3 tools/import_apk_rigs.py               # 只报告
python3 tools/import_apk_rigs.py --write       # 落盘，之后 make assets rigs assets-update
```

17 套从 AnimatorController 拿到 `idle/shoot/walk…` 状态与曲线（曲线解码在
`tools/decode_curves.py`，与仓内其余骨架同一口径）；`SuperFume` 在 APK 里没有
Animator，只能导 rest pose（静态姿势，不播动画）。

命中/溅射特效在 APK 里是 ParticleSystem（`UVModule` 的 Sprite 列表 + `InitialModule`
参数），**不是整帧翻页图**。用 `tools/inspect_apk_effects.py` 列出、反查或导出
（需 `pip3 install "UnityPy>=1.25"`；1.10 读 ParticleSystem typetree 会越界）：

```sh
python3 tools/inspect_apk_effects.py --list Splat      # 看粒子数量/寿命/尺寸与精灵列表
python3 tools/inspect_apk_effects.py --find 豌豆破裂     # 反查哪些粒子系统引用了某张精灵
python3 tools/inspect_apk_effects.py --export assets/fx/particles --sprite-id 14704 16968
```

导出后 `make assets assets-update`；运行时命中粒子参数在 `src/scenes/battle.lua` 的
`HIT_BURST`。Sprite 模式下粒子大小由 `startSize` 决定，与原图分辨率无关（星星原图只有 5~9px）。

弹种→粒子类型写在 IL2CPP 里（`Bullet_*.HitZombie` 先 `mov w0, #枚举` 再
`bl CreateParticle.SetParticle`），光看资源猜不出来。拿仓外解包得到的 `dump.cs`
（每个方法行尾带 RVA/Offset）与 `libil2cpp.so` 反查（需 `pip3 install capstone`）：

```sh
python3 tools/inspect_il2cpp_calls.py --callee CreateParticle.SetParticle \
    --enum ParticleType --caller '^Bullet_'
```

只打印 w0；命中若经 `Bullet.HitZombie` 或 `ParticleManager` 包装转发，工具不会自动
跟这层间接，要把包装方法当 `--callee` 再查它的调用方。同目录有 `symbols.tsv` /
`calls.tsv` 预索引时自动用上（后者能只给 `--callee` 做全量反查）。

客户端会把普通/火爆/魅惑/铁质等变体注册成**同一个 prefab 名**（如 `GatlingPeaPrefab`
3 套、`MelonpultPrefab` 4 套）。`REPAIRS` 表按 prefab 根 GameObject 的 pathId 精确
指定要导的那一套，`--only <实体> --write` 可只重导受影响骨架；换 APK 后要重新枚举
同名变体并用卡面立绘核对 pathId。

## 致谢

感谢融合版 Wiki 的维护者整理植物、僵尸与玩法资料，为本项目的规则核对提供参考。
[植物大战僵尸融合版 Wiki](https://wiki.biligame.com/pvzrh)

## 许可

代码（`src/`、`clibs/`、`tools/`、`tests/`、`platform/`、`website/`、`Makefile`、`run.sh`、`play.cmd`）以 MIT 授权，
见 [LICENSE](LICENSE)。除 [素材清单](assets/SOURCE.json) 标明的项目原创美术外，
`assets/`、`data/` 的游戏内容解包自《植物大战僵尸》客户端与 wiki，
版权归原权利方，仅供非商业同人学习，不随 MIT 授权；`assets/fonts/NotoSansSC-Regular.ttf`
按 SIL OFL 1.1 授权。`3rd/` 下各库版权见其仓库。
