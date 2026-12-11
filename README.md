# PVZ · Soluna Lua 版

基于 [cloudwu/soluna](https://github.com/cloudwu/soluna)（Sokol + ltask）的植物大战僵尸复刻。
独立工程：引擎以 submodule 固定在 `3rd/soluna`（pin `899cca4`），不再需要本地补丁（#127 的
spritemgr 修复已进上游，见 `patches/soluna/README.md`）。素材、配表与骨骼（554 套骨架 +
6068 张被引用的部件贴图）都已随仓库提交，干净克隆不需要工程外任何目录。

## 快速开始

```sh
make setup            # 首次：初始化 submodule（递归）
make engine           # 编译引擎 + extlua sample 模块（→ 3rd/soluna/bin/<plat>/release/）
make data assets rigs # 配表 → Lua、图集、音频、骨骼数据与部件图（默认全量清单）
make lsocket          # 通用网络模块（调试通道 / 后续联网需要）
make tls              # TLS 传输（mbedTLS，https / wss 需要）
./run.sh              # 主菜单 →「冒险模式」进入关卡
```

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

## 已实现

- **297 关全量**：冒险 205 关 + 我是僵尸 92 关，关卡数据直接来自客户端 TextAsset（不需要手抄）
- **关卡运行时**：`src/modes/build.lua` 把 stage 数据构造成 level（卡池去重、预置植物裁边、传送带 42 关、IZ 卡组、
  波次按 `summonLevel` 解锁 + `summonWeight` 加权、每 10 波与末波大波）
- **场景几何**：`src/core/scenes.lua` + `src/core/board.lua`，19 个实测场景（3~8 行、泳池水格、屋顶斜坡），
  World 全部走 `self.board`，M1 的 `Grid` 仅作遗留兼容
- **数值层**：`src/battle/units.lua` 从 `gen/data/units.lua` 投影 482 植物 / 121 僵尸（cost/cd/hp/dmg/interval/
  produce/tags、hp/armor/speedCells/summon*），按 archetype（producer/shooter/instant/wall/platform/support）分派
- **产品壳**：主菜单 → 选关（297 张卡、分页、通关标记）→ 战斗 → 结算（下一关/重试/返回）+ `save.json` 存档
- **我是僵尸**：花阳光放僵尸、每道一个脑子、啃植物掉阳光、清空脑子获胜
- **骨骼动画**：仓库自带 554 套骨架与 6068 张部件贴图（配表/贴图/音频/字体全自包含）；
  `make assets` / `make rigs` 默认按全量清单打包（453 植物 / 102 僵尸 = 555 套，覆盖 297 关实体闭包的 92%，
  25 页 ≈ 400MB VRAM）；只想要 M1 的五个小样时 `make data assets rigs ASSETS_MINIMAL=1`
  （构建快、产物小，但卡面会留白、场上一大批实体没有外观）

## 调试接口（不依赖系统截图）

| 环境变量 | 作用 |
| --- | --- |
| `PVZ_DEBUG=1` | 每 0.25s 输出一行 `[STATE]`（阳光/植物/僵尸/击杀/波次/mode/胜负） |
| `PVZ_AUTOPLAY=1` | 自动打：普通关按卡池贪心种植，IZ 关按红线投放僵尸 |
| `PVZ_TIME_SCALE=N` | 逻辑时间加速 N 倍（1..8） |
| `PVZ_SCENE=battle` | 跳过主菜单直接进战斗 |
| `PVZ_DEBUG_WS=ws://127.0.0.1:9527` | 连调试 hub：每 0.25s 上报 JSON state，可接收 `cmd` |
| `PVZ_FRAME_TRACE=1` | 逐帧打点（场景内/后、present 后），定位“卡在第几帧” |
| `PVZ_ATLAS_TRACE=1` | 打印每个图集包的载入耗时与精灵数 |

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
配表一致性、占位资源基线、图集显存估算、骨架审核报告、联机双开对打全跑一遍，任一失败即中断。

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

## 图集（3 个包，构建期定死）

引擎没有图集卸载 API，且每次 `load_sprites` 都会把最后一页整体重排、整页重传（不新开页，装不下才溢出，
[docs/issue-atlas-page-waste.md](docs/issue-atlas-page-waste.md)）。上游 #128（同帧多次 `load_sprites` 只保留一个
上传槽位、前面的页静默丢失）已由 `f5b0ece` 修好，当前 pin 已包含
（[docs/issue-image-upload-slot.md](docs/issue-image-upload-slot.md)），所以资源在构建期分成 **3 个包**、
启动时一次载入完（约 1.2s），不再按帧串行：

| 包 | 内容 |
| --- | --- |
| `ui` | 178 张 UI 切片 + 主菜单/选关背景 |
| `battle` | 19 张场景背景 + 134 弹道/粒子/阳光 + 全部骨骼部件 |
| `cards` | 卡面立绘（当前启用的实体，最终 482 + 121） |

`make assets`（`tools/atlas_plan.py`）负责装箱与**分辨率裁剪**：骨骼部件按“屏上占比”裁
（中位 0.4，永不低于 1:1），UI 长边封顶 1024、满屏美术 1400、卡面 160；同一 `sid` 跨实体只存一份。
产物：`build/atlas/{ui,battle,cards}.dl` + 页图、`gen/data/atlas.lua`（名字→包/尺寸）、
`build/atlas/parts_plan.json`（部件降采样倍率，`export_rig` 读它）。

```sh
make atlas-report                      # 当前清单的页数/显存估算
make atlas-projection                  # 骨架投影预算（默认工程内 554 套；ATLAS_SRC= 可指更大的 anim-rigs）
make audit-atlas                       # 显存超过 AUDIT_VRAM_MB（默认 512）就失败
make assets rigs                       # 默认口径：全量清单（453 植物 / 102 僵尸）
make assets-full                       # 同一口径 + 重建 refs 清单（ASSET_SRC= 可指向外部快照）
```

全量产物实测：`battle 16 页 / cards 3 页 / ui 6 页 = 25 页 ≈ 400MB` 常驻 VRAM，
`build/atlas` 111MB、`gen/rigs` 17MB（555 个 `gen/rigs/<Key>.lua`，由 `rig.new` 按需 `require`）。
骨架与部件贴图闭包（`assets/anim-rigs` 554 套、`assets/anim-parts` 6068 张，约 142MB）随仓库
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
src/ui       HUD、按钮、文本
src/net      socket 适配（lsocket）、WebSocket / HTTP 客户端、调试客户端；JSON 用 3rd/jsonlua
clibs        我们自己的 C 模块与包装：tls（TLS transport）、lsocket（extlua 包装）、netjs（wasm 网络桥，编进 pvzmat side module）
assets/tls   内置 Mozilla CA bundle（certifi，MPL 2.0）
src/scenes   主菜单、战斗
3rd/soluna   引擎（submodule，pin 899cca4；不含本地补丁）
3rd/lsocket  TCP 库（submodule，cloudwu/lsocket，MIT）
3rd/mbedtls  TLS 库（submodule，Mbed-TLS/mbedtls v3.6.8，Apache-2.0）
3rd/jsonlua  JSON 库（submodule，actboy168/json.lua，MIT，RFC 8259）
patches      对上游的本地补丁（当前为空，见 patches/soluna/README.md）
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
| `anim-rigs` | `rig_entities.full.json` 引用的 554 套 |
| `anim-parts` | 上述骨架用到的 6068 张 + `index.json` |
| `portraits/client` | cards 包会打的 539 条立绘（清单实体 + 关卡闭包里没骨架但有立绘的实体） |
| `backgrounds/client` | `scenes/` 19 张 + menu/levelselect |
| `portraits/wiki`、`backgrounds/wiki` | 配表路径溯源，刻意保留 |
| `ui` / `fx` / `audio` / `fonts` / `tls` | 全量引用，只做体积指纹 |

```sh
make audit-assets     # 闭包外文件必须为 0，且与 assets.lock.json 指纹一致（verify 里跑）
make assets-prune     # 列出冗余（python3 tools/check_assets.py --prune --write 才删）
make assets-update    # 素材变动后重写 assets/assets.lock.json
```

## 许可

代码（`src/`、`clibs/`、`tools/`、`tests/`、`website/`、`Makefile`、`run.sh`）以 MIT 授权，
见 [LICENSE](LICENSE)；`assets/`、`data/` 不在 MIT 范围内。

## 素材与版权

`assets/`、`data/` 下的贴图、音频、字体与配表解包自《植物大战僵尸》客户端与 wiki，版权归
原权利方，仅供非商业同人学习与离线运行（不随 MIT 授权）；`3rd/` 下的引擎与第三方库版权见各自
仓库（soluna / lsocket / jsonlua 为 MIT，mbedTLS 为 Apache-2.0，内置 CA bundle 为 MPL-2.0）。