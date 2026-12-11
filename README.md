# PVZ · Soluna Lua 版

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask）的植物大战僵尸复刻。
独立工程：引擎以 submodule 固定在 `3rd/soluna`（pin `899cca4`），带两份本地补丁：
`patches/soluna/0003-miniaudio-vorbis.patch`（给 miniaudio 编入 stb_vorbis，否则 ogg 放不了）与
`patches/soluna/0004-web-msaa.patch`（wasm 里给 canvas 开 antialias，否则 Web 端自绘 UI 的圆角
差一级 1px 台阶）；`make engine` / `web-ext` 会幂等打上，Docker 构建也会。素材、配表与骨骼（568 套骨架 +
6214 张被引用的部件贴图）都已随仓库提交，干净克隆不需要工程外任何目录。

## 快速开始

```sh
make setup            # 首次：初始化 submodule（递归）
make engine           # 编译引擎 + extlua sample 模块（→ 3rd/soluna/bin/<plat>/release/）
make data assets rigs # 配表 → Lua、图集、音频、骨骼数据与部件图（默认全量清单）
make lsocket          # 通用网络模块（调试通道 / 后续联网需要）
make tls              # TLS 传输（mbedTLS，https / wss 需要）
./run.sh              # 主菜单 →「冒险模式」进入关卡
```

> Python 侧需要 Pillow 与 fonttools：`make data` / `make assets` 会自动触发 `make font`，
> 用完整 Noto 源字体裁出 runtime 小字库。缺依赖时先 `pip3 install pillow fonttools`。

## Web 版（Docker）

浏览器端是 soluna 的 wasm 构建，整条链（emcc → 配表/图集 → vite → nginx）都在镜像里，
不需要本机装 emcc / node / Pillow：

```sh
git submodule update --init --recursive   # 镜像不联网 clone 子模块，构建上下文要带 3rd/
tools/run_web.sh                          # 构建 + 启动 → http://localhost:8090（Ctrl+C 停止）
```

常用变体：`--detach` 后台运行，`--no-build` 直接跑现有镜像，`--port 8080` 换端口
（默认 8090 被占用时会自动顺延到下一个空闲端口）；等价于 `make web WEB_ARGS="--detach"`。底层就是 `docker build` + `docker run`：

```sh
docker build -t pvz-web:web .
docker run --rm -p 8090:8080 pvz-web:web
```

构建阶段按输入切分，docker 层缓存跟着生效：改 `src/` / `main.game` 只重跑站点打包
（实测 5s），改 `assets/`、`data/` 才重跑资源管线（图集按包并行，全量口径约 25s），
只有动 `3rd/` 才重编 wasm。所以迭代时照旧跑 `tools/run_web.sh` 即可，不用等整条链。

### 开发模式（改完刷浏览器就生效）

```sh
make web-dev                 # = tools/run_web.sh --dev
make web-dev WEB_ARGS="--watch"   # 再盯住新增/删除的文件
```

推到 `main` 会自动部署到 Cloudflare Workers（静态资源，配置在 `wrangler.jsonc`）：
`.github/workflows/deploy-workers.yml` 用仓库 Secrets `CLOUDFLARE_API_TOKEN` /
`CLOUDFLARE_ACCOUNT_ID` 跑 `wrangler deploy`；本机也可以 `npx wrangler@4 login` +
`make deploy`（不用 CI 的 token）。细节见 [`website/README.md`](website/README.md) 的「部署」一节。

`--dev` 不重建镜像：站点壳（`index.html` + JS + wasm 运行时）从镜像里解包一次到
`build/dev/html`，然后把工作区的 `src/`、`gen/`、`build/atlas`、`build/audio`、
`assets/fonts`、`assets/audio`、`main.game` 直接挂进容器。**改文件存盘 → 刷浏览器**，整套重启（含
容器）约 0.4s；站点清单（`game/manifest.json`）由 `tools/web_root.py` 按
`build/stream_plan.json` 现算，口径与 `prepare-runtime.mjs` 一致并有实测比对。

注意：站点壳（`website/src/*.ts`、`index.html`）来自镜像，改了壳仍要正常构建一次；
新增/删除文件（新 Lua 模块、图集页数变化）需重算清单——`--watch` 会自动做。

国内访问 Docker Hub 被墙时，镜像基座走加速站（脚本默认就是 `docker1.hanxi.cc`）；
海外想直连 docker.io：

```sh
tools/run_web.sh --dockerhub docker.io
# 或手工：docker build --build-arg DOCKERHUB=docker1.hanxi.cc -t pvz-web:web .
```

需要支持 WebGPU 的浏览器，且页面要处于 crossOriginIsolated（`-pthread` 运行时依赖
SharedArrayBuffer）；`docker/nginx.conf` 已带上 COOP/COEP。镜像里 `main.game` 的
`extlua_preload : pvzmat` 由 `bin/wasm/pvzmat.wasm` 满足：该 extlua side module 同时
提供骨骼镜像材质与浏览器网络桥（`soluna.netjs`），行为与 native 一致。细节见
[`website/README.md`](website/README.md)。

Web 是「边玩边下」：界面已全部自绘，首屏只等字体 + 配表 + 运行时代码（64 个文件，约
3.4MB），音频拆成两层在后台预取——菜单曲 + 音效（1.4MB）紧跟卡面，
其余 BGM（11.2MB）排在最后，曲子晚到时 `src/audio/audio.lua` 会重试接上。soluna 起来之前
站点壳先显示「游戏背景 + 胶囊进度条 + 贴士」的加载页，出第一帧后淡出，不再是黑屏。
启动后站点壳在后台并行预取卡面与战斗包，进关/进选关前由 `src/boot/assets.lua` 等对应
文件到齐（浏览器里用 `?pvz_stream=0` 退回全量；`make assets STREAM_MODE=all` 是构建期彻底关掉）。
手机端的小包模式（`make assets INITIAL_LEVELS=N` 标首包）、包级口径与实测数字见
[docs/asset-streaming.md](docs/asset-streaming.md)。

> 浏览器有 autoplay 策略：页面加载后需要先点一下（例如「开始游戏」）才会出声，
> 菜单 BGM 也随之开始；native 无此限制。

## 已实现

- **297 关全量**：冒险 205 关 + 我是僵尸 92 关，关卡数据直接来自客户端 TextAsset；
  `data/client/stages.json` 的 `maxWave / theSun / prePlant / usePlant / zombiesToAppear / izPlants /
  zombietTypes` 已逐关与 APK 原文核对（APK 不含逐波构成，波次由 `build.lua` 按总波数生成）
- **关卡运行时**：`src/modes/build.lua` 把 stage 数据构造成 level（卡池去重、预置植物裁边、传送带 42 关、IZ 卡组、
  首波/间隔 0 视为未填、波次按 `summonLevel` 解锁 + `summonWeight` 加权、每 10 波与末波大波）
- **入场表现**：左右扫场相机 + “准备 / 安放 / 开战”大字；种植破土（从土里顶出来 + 泥块飞溅，
  见 `src/view/actors.lua` 的 `sprout`）、选卡后实体跟随鼠标的落点预览、枪口火光、子弹命中与爆炸帧特效
  （入场可用 `PVZ_SKIP_INTRO=1` 跳过）
- **场景几何**：`src/core/scenes.lua` + `src/core/board.lua`，19 个实测场景（3~8 行、泳池水格、屋顶斜坡），
  背景锚点可按场景单独指定；网格沿用实测格高（6 行泳池底行被画布切掉半截，与背景美术一致），
  只有溢出一整格以上才裁格，避免把植物落点和背景格线拉开。
  World 全部走 `self.board`，M1 的 `Grid` 仅作遗留兼容
- **数值层**：`src/battle/units.lua` 从 `gen/data/units.lua` 投影 482 植物 / 121 僵尸（cost/cd/hp/dmg/interval/
  produce/tags、hp/armor/speedCells/summon*），按 archetype（producer/shooter/instant/wall/platform/support）分派
- **产品壳**：主菜单 → 选关（297 张卡、分页、通关标记）→ 战斗 → 结算（下一关/重试/返回）+ `save.json` 存档
- **设置页**：中文/English 即时切换、音乐/音效音量、静音；语言与音量落 `save.json` 的
  `settings.lang` / `music_volume` / `sfx_volume` / `muted`，重启保持
- **系统字体**：与 [cloudwu/deepfuture](https://github.com/cloudwu/deepfuture) 同一套策略——
  中英共用一组带拉丁字形的系统 CJK 候选（微软雅黑 / PingFang SC / 文泉驿 / Noto Sans CJK…），
  找不到时回退 `build/fonts/NotoSansSC-Regular.ttf`（由完整 `assets/fonts/NotoSansSC-Regular.ttf`
  在 `make font` 时按游戏实际用字裁剪，约 0.7MB；中英共用）；设置页显示当前实际字体与来源
- **音频**：菜单/选关一首、战斗按场景切曲（白天/夜晚/泳池/屋顶/海滩…），末波切 boss，
  大波警报；音乐/音效走两条 bus，音量与静音实时生效
- **我是僵尸**：花阳光放僵尸、每道一个脑子、啃植物掉阳光、清空脑子获胜
- **骨骼动画**：仓库自带 568 套骨架与 6214 张部件贴图（配表/贴图/音频/字体全自包含）；
  `make assets` / `make rigs` 默认按全量清单打包（453 植物 / 102 僵尸 = 569 套，覆盖 297 关实体闭包的 94%，
  20 页 ≈ 320MB VRAM）；只想要 M1 的五个小样时 `make data assets rigs ASSETS_MINIMAL=1`
  （构建快、产物小，但卡面会留白、场上一大批实体没有外观）

## 调试接口（不依赖系统截图）

| 环境变量 | 作用 |
| --- | --- |
| `PVZ_DEBUG=1` | 每 0.25s 输出一行 `[STATE]`（阳光/植物/僵尸/击杀/波次/mode/胜负） |
| `PVZ_AUTOPLAY=1` | 自动打：普通关按卡池贪心种植，IZ 关按红线投放僵尸 |
| `PVZ_SKIP_INTRO=1` | 跳过入场扫场与“准备/安放/开战”大字（自动打法默认也跳过） |
| `PVZ_TIME_SCALE=N` | 逻辑时间加速 N 倍（1..8） |
| `PVZ_SCENE=battle` | 跳过主菜单直接进战斗 |
| `PVZ_DEBUG_WS=ws://127.0.0.1:9527` | 连调试 hub：每 0.25s 上报 JSON state，可接收 `cmd` |
| `PVZ_FRAME_TRACE=1` | 逐帧打点（场景内/后、present 后），定位“卡在第几帧” |
| `PVZ_ATLAS_TRACE=1` | 打印每个图集包的载入耗时与精灵数 |
| `PVZ_ATLAS_ONLY=<包名>` | 只载入一个图集包（如 `battle_00`），排查缺图 |
| `PVZ_STREAM=0` | 关掉边玩边下，退回启动全量加载（native 默认就是全量；Web 用 `?pvz_stream=0`） |
| `PVZ_STREAM=1` | 在 native 等其它端强制打开门控（配合外部投递器） |
| `PVZ_STREAM_TIMEOUT=N` | 进场景前等资源的超时秒数（默认 60，超时按缺资源进场景） |
| `PVZ_STREAM_STRIKES=N` | 连续超时几次才全局降级（默认 2） |
| `PVZ_STREAM_STRICT=1` | 永不降级：没资源就一直等，不错图 |

Web 侧的 `PVZ_*` 从 query string 注入（`?pvz_stream=0&pvz_atlas_trace=1`）：emcc 没加
`-s ENV=`，不注入的话 `os.getenv` 在 wasm 里都是 nil（[runtime.ts](website/src/runtime.ts)）。

```sh
PVZ_SCENE=battle PVZ_AUTOPLAY=1 PVZ_DEBUG=1 PVZ_TIME_SCALE=4 ./run.sh
make autotest                                   # 后台启动窗口，读 [STATE] 断言里程碑
make autotest ARGS="--stage 1034 --timeout 240" # 指定关卡（IZ 关只看结果不看通关）

make hub        # 另开终端：调试 hub（WS + agent HTTP，127.0.0.1:9527）
PVZ_DEBUG_WS=ws://127.0.0.1:9527 PVZ_SCENE=battle ./run.sh
make test-ws    # WebSocket 客户端自测（本地 echo server）
make test-http  # HTTP 客户端自测（纯函数单测 + 本地 echo server）
make test-tls   # TLS 自测（https / wss / 证书校验 / 降级拦截）
make test-web   # Web 桥 JS 库 + Lua 适配层
make test-hub   # 调试 hub：agent HTTP + WS 链路
```

### 一键门禁

```sh
make verify      # test + verify-levels + audit-content + audit-visuals + audit-atlas + audit-rigs + test-match
```

`make verify` 是提交前/CI 的唯一入口：纯 Lua 逻辑（含帧同步与 297 关构建）、297 关各跑 1800 tick、
配表一致性、占位资源基线、图集显存估算、流式分包完整性、骨架审核报告、联机双开对打全跑一遍，任一失败即中断。

```sh
make verify-levels  # 297 关构建 + 各跑 1800 tick（零 GUI，约 1.3s）
make parity         # 关卡台账 -> docs/parity-levels.md（297 关的口径/分章/逐关速览）
```

## 联机合作地基（P7）

输入统一走 [`src/battle/host.lua`](src/battle/host.lua)：单机是 `Host` 的 loopback（`slots=1, delay=0`），
联机是同一份输入包两端各自应用，每 30 帧比 `World:hash()`。

| 模块 | 职责 |
| --- | --- |
| `src/net/lockstep.lua` | 输入延迟环：submit/flush/receive/ready/take/check（缺包就卡帧，不先跑后补） |
| `src/battle/host.lua` | 命令→World 的唯一入口、合作半场校验、录制/回放、哈希上报 |
| `src/net/match.lua` | 房间服适配层：welcome/start/input/hash/desync/peer_left |
| `tools/match_server.py` | WS 房间服：房间码、满 2 人开局、转发、desync 广播 |

```sh
make test-match  # 房间服协议（Python 22 项）+ 双 Lua 客户端真对打 300 帧比对哈希
```

回滚开关：`PVZ_LEGACY_BATTLE=1` 让战斗场景绕过 Host 直接改 World（仅排查用）。

## 内容真值层（297 关 / 482 植物 / 121 僵尸）

`make data` 生成四张表（都由 `tools/gen_data.py` 写出，不要手改）：

| 文件 | 内容 |
| --- | --- |
| `gen/data/stages.lua` | 297 关元数据（列表页/选关只需要这些） |
| `gen/data/stage_units.lua` | 每关的卡池、预置植物、出怪池、IZ 字段、tips（按 id 懒查） |
| `gen/data/units.lua` | 482 植物 + 121 僵尸的数值（客户端真值优先）与美术可用性 |
| `gen/data/scenes.lua` | 19 场景的行列、水路、网格几何（1920×1080 画布） |

实体闭包口径：`usePlant ∪ prePlant ∪ izPlants` 与 `zombiesToAppear ∪ izZombies`。
只用卡池会得到 312/114，漏掉 `prePlant`/`izPlants` 额外引入的约 170 个植物。

访问统一走 [`src/data/catalog.lua`](src/data/catalog.lua)；一致性由
[`src/data/validate.lua`](src/data/validate.lua) + [`tests/content.lua`](tests/content.lua) 把关。

```sh
make audit-content   # 297 / 205 / 92 / 42 + 482 / 121 + 19 场景的一致性门禁
make units           # 实体台账 -> docs/units-ledger.md（骨架/立绘/数值齐备度）
make audit-visuals   # src 里彩色 quad 占位计数（基线只减不增）
make perf            # 帧时间基准，读 [STATE] 的 cpu/avg/max（需沙箱外运行）
```

客户端 `prePlant`/`izPlants` 的格子坐标是 0-based，生成时统一 +1 转成 Lua 的 1-based；
`level1288` 在 Day 场景摆了第 6 行（草坪外），这是客户端数据现状，validate 只告警，构建关卡时裁剪。

## 图集（按装载时机分包，构建期定死）

引擎没有图集卸载 API，且每次 `load_sprites` 都会把最后一页整体重排、整页重传；好在它会往最后一页
里继续装（装不下才新开页），所以按需追加小包只多一次页尾重排，不会每包浪费一整页
（[docs/issue-atlas-page-waste.md](docs/issue-atlas-page-waste.md)）。上游 #128（同帧多次 `load_sprites` 只保留一个
上传槽位、前面的页静默丢失）已由 `f5b0ece` 修好，当前 pin 已包含
（[docs/issue-image-upload-slot.md](docs/issue-image-upload-slot.md)）。

于是资源在构建期按「装载时机」分包，名字写进 `gen/data/stream.lua`：

| 包 | 内容 |
| --- | --- |
| `cards` | 卡面立绘（549 条，选关前需要） |
| `battle_00`.. | 19 张场景背景 + 弹道/粒子/阳光/割草机 + 全部骨骼部件，按 297 关播放序**首次使用**切成每包约 1 页 |

- native 与全量构建（`make assets STREAM_MODE=all`）：启动时 `sprites.load()` 把所有包
  一次载入，与以前一致。
- Web（`mode=stream`，默认）：界面自绘，首屏 `boot = {}`，不载任何图集；卡面/战斗包由
  [`src/boot/assets.lua`](src/boot/assets.lua) 在进关/进选关前等文件到齐再 `sprites.ensure`，
  站点壳在后台并行预取（[docs/asset-streaming.md](docs/asset-streaming.md)）。
- 骨架按包聚合成 `gen/rigs/tier_<包>.lua`：运行时一个包 `require` 一次（逐实体的
  `gen/rigs/<Key>.lua` 只给离线工具用，不进站点）。

`make assets`（`tools/atlas_plan.py`）负责装箱与**分辨率裁剪**：骨骼部件按“屏上占比”裁
（中位 0.4，永不低于 1:1），场景背景 1400、卡面 160；同一 `sid` 跨实体只存一份。
UI 全部由 `src/ui/theme.lua` 用 quad 自绘，不占图集；风格按 PvZ 2009「草坪台账」
（亮绿草坪底 + 奶油/薄荷纸卡 + 青柠主色 + 深可可棕描边与硬投影）。圆角/胶囊按**整设备像素**
切横条，绘制时在一个把缩放抵消成 1 的 layer 里画（换窗口比例时懒重建一次），所以相邻横条
严丝合缝——既不会在非整数缩放下漏出 1px 横线，半透明色也不会叠两遍；圆弧左右沿再补
覆盖率抗锯齿边条（描边与填充共用同一套 band），边缘没有肉眼可见的锯齿；不再加白色高光条，
文字与元件按 WCAG 2.1 对比度 / 色弱口径取值（见 [`docs/conventions.md`](docs/conventions.md#ui--文案--字体)）。
产物：`build/atlas/<包>.dl` + 页图、`gen/data/atlas.lua`（名字→包/尺寸）、`gen/data/stream.lua`（包顺序 /
每包文件 / 实体→包）、`build/atlas/parts_plan.json`（部件降采样倍率，`export_rig` 读它）。

```sh
make font                              # 完整 Noto 源字体 → build/fonts 小字库（新增文案后重跑）
make atlas-report                      # 当前清单的页数/显存估算（按包累积装箱算，不是包数×16MB）
make atlas-projection                  # 骨架投影预算（默认工程内 568 套；ATLAS_SRC= 可指更大的 anim-rigs）
make audit-atlas                       # 显存超过 AUDIT_VRAM_MB（默认 512）就失败
make audit-stream                      # 包文件齐全 + 297 关实体都分到了包 + 两份口径一致（Web 漏配即隐形）
make assets STREAM_MODE=all            # 构建期关掉边玩边下（启动全量）
make assets INITIAL_LEVELS=3           # 小包预置：前 3 关用到的包标 initial
make stream-packs PACK=full|small      # 打包清单：整包 / 小包（需先 prepare:runtime）
make assets rigs                       # 默认口径：全量清单（453 植物 / 102 僵尸）
make assets-full                       # 同一口径 + 重建 refs 清单（ASSET_SRC= 可指向外部快照）
```

全量产物实测：`18 个包、20 页 ≈ 320MB` 常驻 VRAM（分多包不额外占显存），
`build/atlas` 88MB、`gen/rigs` 18MB（569 套骨架：运行时读 17 个 `tier_<包>.lua`，
离线工具读 569 个 `gen/rigs/<Key>.lua`）。
骨架与部件贴图闭包（`assets/anim-rigs` 568 套、`assets/anim-parts` 6214 张，约 148MB）随仓库
提交，`make assets-full` 默认直接读工程内快照；要从网页版工作区刷新时传
`ASSET_SRC=../public/assets`（会顺带把清单引用到的 rig/部件回写到 `assets/`）。

访问统一走 [`src/view/sprites.lua`](src/view/sprites.lua)：`bundle(name)` / `get(name)` / `size(name)`，
不提供卸载（引擎不支持）；`[ATLAS]`/`[FRAME]` 调试开关见下文。

卡面立绘取 `sprites.get(<实体 key>)`；没有 portrait 的实体（如 `PeaPuff` / `LilyPad`）由
[`src/ui/hud.lua`](src/ui/hud.lua) 的 `Hud:card_visual` 用骨架 idle 首帧兜底。场上同理：缺骨架的实体由
[`src/view/actors.lua`](src/view/actors.lua) 退到立绘静态绘制（不动但可见），不是隐形占位。

## 目录

```
src/core     时钟、网格（纯逻辑）
src/battle   世界、数值表（纯逻辑，不依赖 soluna，可无头测试）
src/modes    关卡定义（M1 为 1-1）
src/view     骨骼播放器 rig、实体外观 actors、画布、精灵、精灵表
src/ui       HUD、按钮、文本、滑条、主题、i18n（中英文案/单位名）
src/net      socket 适配（lsocket）、WebSocket / HTTP 客户端、调试客户端；JSON 用 3rd/jsonlua
clibs        我们自己的 C 模块与包装：tls（TLS transport）、lsocket（extlua 包装）、netjs（wasm 网络桥，编进 pvzmat side module）
assets/tls   内置 Mozilla CA bundle（certifi，MPL 2.0）
src/scenes   主菜单、战斗
3rd/soluna   引擎（submodule，pin 899cca4；本地补丁只有 patches 里的 0003）
3rd/lsocket  TCP 库（submodule，cloudwu/lsocket，MIT）
3rd/mbedtls  TLS 库（submodule，Mbed-TLS/mbedtls v3.6.8，Apache-2.0）
3rd/jsonlua  JSON 库（submodule，actboy168/json.lua，MIT，RFC 8259）
patches      对上游的本地补丁（0003-miniaudio-vorbis、0004-web-msaa，见 patches/soluna/README.md）
website      wasm 站点壳（加载预构建运行时 + 游戏文件，不参与编译）
tools        gen_data / pack_atlas / pack_audio / export_rig / autotest / debug_hub / ws_echo_server
gen          构建期生成（配表 Lua、骨骼 Lua），不入库
build        运行时资源（PNG、.dl、lsocket 动态库），不入库
docs         工程规范（conventions）、引擎约束、网络层与架构决策
```

## 引擎约束

见 [docs/engine-notes.md](docs/engine-notes.md)：soluna 的变换是「定点 + 相似变 换」，
`batch:add` 只有平移、`layer` 只支持单标量缩放、无法水平镜像。前两条在工程内消化
（layer 包裹、非均匀缩放取均值）；水平镜像走上游 extlua `perspective_quad` 材质，
不改引擎（见 `src/material/perspective_quad.lua`，背景见 [docs/issue-sprite-flip.md](docs/issue-sprite-flip.md)）。

外部 C 模块（`lsocket`、材质 `sample`）都走引擎自带的 extlua 机制：模块自带 Lua API 替身，
不要求引擎导出符号，因此引擎保持官方 pin。详见 [docs/network.md](docs/network.md)。

## 素材快照（闭包 + 指纹）

`assets/` 只放构建真正引用的文件（闭包快照），原始解包源（11061 张部件、1559 套骨架、
Spine `anim/`、`tmp/*.apk`）在仓库外且已 gitignore；口径记录在
[`assets/SOURCE.json`](assets/SOURCE.json)：

| 目录 | 闭包口径 |
| --- | --- |
| `anim-rigs` | `rig_entities.full.json` 引用的 568 套（其中 14 套按 APK prefab 补导，见下） |
| `anim-parts` | 上述骨架用到的 6214 张 + `index.json` |
| `portraits/client` | cards 包会打的 549 条立绘（清单实体 + 关卡闭包里没骨架但有立绘的实体；其中 10 张来自 `portraits/wiki`，因为 APK 没有这些实体的贴图） |
| `backgrounds/client` | `scenes/` 19 张（菜单/选关背景已删，UI 自绘） |
| `portraits/wiki`、`backgrounds/wiki` | 配表路径溯源，刻意保留 |
| `fx` / `audio` / `fonts` / `tls` | 全量引用，只做体积指纹（fx 含太阳/割草机等玩法美术；fonts 保留完整 Noto 源字体，runtime 用 `build/fonts` 小字库） |

```sh
make font             # 完整 Noto 源字体 → build/fonts 小字库（新增文案后重跑）
make audit-assets     # 闭包外文件必须为 0，且与 assets.lock.json 指纹一致（verify 里跑）
make assets-prune     # 列出冗余（python3 tools/check_assets.py --prune --write 才删）
make assets-update    # 素材变动后重写 assets/assets.lock.json
```

### 关卡里的实体 id ≠ APK 里的美术名

客户端自己的美术名一堆拼写错误，按名字匹配会把这些实体判成“没有美术”，实际贴图就在包里：

| 关卡 id | APK prefab | 备注 |
| --- | --- | --- |
| `BlowerPumpkin` | `BloverPumpkinPrefab` | 少一个 w |
| `LaternMagnet` | `LanternMagnetPrefab` | 少一个 n |
| `SqusahPumpkin` | `SquashPumpkinPrefab` | Squash |
| `ScaredSun` | `ScaredySunPrefab` | Scaredy |
| `BigGatling` | `BigGatlingPeaPrefab` | — |
| `CacstusStar` | `CactusStarPrefab` | Cactus |
| `PickaxeStar` | `PiackaxeStarPrefab` | Piackaxe |
| `HugeWallNut` | `HugeNutPrefab` | — |
| `IronFume` | `BucketFumePrefab` | 铁桶大喷菇 |
| `ThreeNut1` | `ThreeNutPrefab` | 高坚果射手 |
| `TorchSpike` | `TorchMinePrefab` | — |

这 11 个（加 `SuperFume` / `Present` / `UltimateFume` 共 14 套）已经按 APK prefab 的 rest pose 导成
`assets/anim-rigs/<关卡 id>.json`（部件贴图在 `assets/anim-parts/`），**骨架文件一律以关卡 id 命名**，
因此不需要别名。注意：APK 的 prefab 用 Animator + AnimatorController 驱动，没有单独的 AnimationClip，
所以这 14 套只有静态姿态（不摇摆、不播 shoot），与 APK 里的 Spine 烘焙帧不同源。

重导（需要 `pip3 install "UnityPy==1.10.18"`，APK 放 `tmp/pvz4.1.apk`）：

```sh
python3 tools/import_apk_rigs.py                  # 只报告能导哪些
python3 tools/import_apk_rigs.py --write          # 写回 assets/，之后 make assets rigs assets-update
```

另外 10 个实体（`BigSeaShroom`、`PortalPea`、`ExtraPot`、`plant-0222`、`plant-1426`、`GarlicDoubleShooter`、
`CactusUmbrella`、`UltimatePotatoNut`、`SeaCactus`、`Jalakelp`）在 APK 里只有 Skeleton 数据、没有 prefab 与部件贴图，
它们的立绘是从 `assets/portraits/wiki/plants/` 拷进 `portraits/client` 的（同一套游戏美术，尺寸 256px），
卡面与场上走“无骨架 → 立绘静态”兜底。剩下的 `Tower_*` 只有塔防模式的卡片图，没有场上美术。

## 许可

代码（`src/`、`clibs/`、`tools/`、`tests/`、`website/`、`Makefile`、`run.sh`）以 MIT 授权，
见 [LICENSE](LICENSE)；`assets/`、`data/` 不在 MIT 范围内。

## 素材与版权

`assets/`、`data/` 下的贴图、音频、字体与配表解包自《植物大战僵尸》客户端与 wiki，版权归
原权利方，仅供非商业同人学习与离线运行（不随 MIT 授权）；其中 `assets/fonts/NotoSansSC-Regular.ttf`
来自 Google Fonts 的 Noto Sans SC，按 SIL OFL 1.1 授权（见 `assets/fonts/OFL.txt`）。
`3rd/` 下的引擎与第三方库版权见各自仓库（soluna / lsocket / jsonlua 为 MIT，
mbedTLS 为 Apache-2.0，内置 CA bundle 为 MPL-2.0）。