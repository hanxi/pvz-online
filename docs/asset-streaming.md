# Web 边玩边下（流式资源加载）

Web 版以前是「一次性把 133MB 拉完才启动」：`website/public/game/manifest.json` 列全部文件，
`main.ts` 串行 `await`，`src/view/sprites.lua` 启动即 `load()` 全部图集。现在改成
**首屏只等必需集，其余后台预取，进场景前等对应文件到齐**。

原生版不做这件事（素材本来就在磁盘上，`sprites.load()` 把全部包依次 ensure；代价是比拆包前多
若干次「整页重排重传」，`PVZ_ATLAS_TRACE=1` 可看每包耗时）。

## 1. 结论与两条硬约束

可行，但只能落在「场景/关卡粒度按需装载 + 后台预取」，不能做成战斗中随时补齐：

- **引擎没有图集卸载**：`spritemgr` 的页只增不减。全流程玩到底，VRAM 仍趋近今天的 304MB
  （不比现状差，但不要指望降显存）。
- **每次 `load_sprites` 都会把最后一页整页重排重传**（页上 911 个 sprite 时约 4.4ms，
  实测见 [issue-atlas-page-waste.md](issue-atlas-page-waste.md)）。所以装载只发生在
  进关前/进选关前，一帧里几次 `ensure`，不在战斗中途补。

反过来说，「分包」几乎不额外吃显存：引擎会往最后一页里继续装，装不下才新开页。
`tools/atlas_plan.py` 的显存估算也按这个口径算（battle_* 累积装箱，不是「包数 × 16MB」）。

## 2. 开关：构建期一份口径 + 运行时覆盖

`tools/atlas_plan.py` 把交付模式同时写进 `gen/data/stream.lua` 与 `build/stream_plan.json`
（同一份数据的两次输出，`make audit-stream` 会交叉校验两份口径）：

- `mode = "stream"`（默认）：启动只拿 boot，其余按需 + 后台预取。
- `mode = "all"`（`make assets STREAM_MODE=all`）：启动拿全部，Lua 直接 `sprites.load()`。

运行时的判定（`src/boot/assets.lua`，优先级从高到低）：

```lua
M.mode = (gen/data/stream.lua).mode          -- 构建期口径
M.enabled = M.mode == "stream"
        and os.getenv("PVZ_STREAM") ~= "0"
        and (os.getenv("PVZ_STREAM") == "1" or soluna.platform == "wasm")
```

- native：素材在本地，默认关（`src/main.lua` 走 `sprites.load()`，与改动前一致）。
- Web：默认开，`src/main.lua` 走 `sprites.load_boot()`；UI 已自绘，`boot = {}`，首屏不载图集。
- 其它端要开：构建期 `STREAM_MODE=stream` + 运行时 `PVZ_STREAM=1`（见第 7 节）。
- `PVZ_STREAM=0`：任何端强制退回全量。
- `PVZ_STREAM_TIMEOUT=N`：等资源超时（默认 60s）。
- `PVZ_STREAM_STRIKES=N`：连续超时几次才全局降级（默认 2，一次网络抖动不该整局缺资源）。
- `PVZ_STREAM_STRICT=1`：永不降级，宁可等也不缺图。

**Web 上的 env 来自 query string**：`website/src/main.ts` 把 `?pvz_stream=0` 这类 key
转成 `PVZ_STREAM=0` 传给 `Module.ENV`（见 [website/src/runtime.ts](../website/src/runtime.ts)）。
emcc 构建没加 `-s ENV=`，不这么传的话 `os.getenv` 在 wasm 里一律是 nil——`PVZ_ATLAS_TRACE`
等老调试开关同理，现在一并可用：`http://localhost:8090/?pvz_stream=0&pvz_atlas_trace=1`。

## 3. 构建侧：按「关卡播放序首次使用」分包

`tools/atlas_plan.py` 的产出：

| 产物 | 内容 |
| --- | --- |
| `build/atlas/cards.dl` + `cards/pNN.png` | 卡面立绘 539 条 |
| `build/atlas/battle_NN.dl` + `battle_NN/pNN.png` | 背景/弹道/特效/割草机 + 骨骼部件，按首次使用切包 |
| `gen/data/atlas.lua` | `name -> { bundle, w, h }`（运行时查表） |
| `gen/data/stream.lua` | `mode`、包顺序、每包文件与字节数、`initial` 标记、`entities[id] -> { bundles, rig }`、`scenes[sceneKey] -> 包` |
| `build/stream_plan.json` | 同一份数据的 JSON（`mode` + `tiers[{name, initial, files}]`，`prepare-runtime` 直接消费） |
| `build/atlas/entity_bundles.json` | 实体 → 包（`export_rig` 写 `gen/rigs.lua` 的 `bundle`/`tier` 字段用） |
| `gen/rigs/tier_<包>.lua` | 该层全部骨架的表（`export_rig.py` 聚合；运行时一个包 `require` 一次） |

分包规则：

1. `cards` 一包；菜单/选关/HUD/进度条全部由 `src/ui/theme.lua` 用 quad 自绘，不占图集。
2. 弹道/粒子/阳光/割草机等玩法美术任何一关都要，进 `battle_00`；19 张场景背景按场景第一次出现的关卡归包。
3. 其余部件按「冒险 205 关 → IZ 92 关」的播放顺序，**第一次被用到**时进当时的包；
   每包约 1 页原始像素（`BUNDLE_TEXEL`）。同一实体的部件整组进同一个包（切包只发生在实体之间）。
4. 没有任何关卡引用的素材单独进 `battle_extra`（正常流程不会下载）。
5. 每个 `sid` 只归属一个包（同名 sprite 在引擎里只能有一份）。**共享部件**会让一个实体跨两个包
   （共享件在更早的包），所以 `entities[id].bundles` 是列表，进关时把列表里的包全部等到。

顺序为什么是「冒险在前」：选关页默认先开冒险，玩家顺着玩时每关新增的包最少。

## 4. 运行时门控

`src/boot/assets.lua`：

| 接口 | 作用 |
| --- | --- |
| `M.level_need(stage_id)` | 本关需要的文件：`common` + `cards` + 各实体的包与骨架表 + 场景背景包 |
| `M.hub_need()` | 选关页：`cards`（卡面立绘；Web 字体走 `build/fonts` 小字库） |
| `M.ready(path)` | 文件是否已到本地（`soluna.lfs.attributes`，结果 memo） |
| `M.gate(need)` | 有缺文件就返回挂起门，否则 nil（不用等） |
| `Gate:update(dt)` | `waiting` / `ready` / `timeout`；就绪检查每 `M.poll`（默认 6）帧一次（每次都是 cross-thread stat） |
| `M.install(need)` | 就绪后 `sprites.ensure(每个包)` + `fonts.ensure(每个字体)` |
| `M.note_timeout()` | 超时计数；连续 `M.strikes` 次才置 `degraded`（`strict` 下永不） |
| `M.tick()` | 启动后 2s 检查站点壳写的探针文件，确认「主线程后写的文件 worker 能看到」 |

`src/app.lua`：`App:switch` 里先问场景的 `preload()`，需要等就挂起门，`App:frame` 期间
画进度条并暂停场景逻辑；`ready` 后 `install`，**隔一帧**才 `enter`（图集页上传发生在
下一帧 `render.frame` 开头）。

**装包与 `enter` 一律在帧任务里做，不在输入回调里直接做。** 文件都已就位（`gate` 为
nil）时 `App:activate` 也只登记 `scene.pending`，由下一帧的 `App:gate_frame` 调
`install`、再隔一帧 `enter`。原因是 `install` 里的 `load_sprites` 会给渲染服务发消息
并让出：在点「开始游戏」这类输入回调里让出时，主循环会继续跑**还没 `enter` 的场景帧**
（`battle.world` / `level_select.lists` 全是 nil）→ 每帧抛错，Web 上表现为整页卡死。
`pending` / `entering` 期间输入也会被丢弃，不会打到半初始化的场景上（回归见
[tests/app.lua](../tests/app.lua)）。

`src/scenes/battle.lua` / `level_select.lua` 各自实现 `preload()`：

```lua
function M:preload(params)
        local id = (params and params.stage_id) or tonumber(os.getenv("PVZ_STAGE") or "") or nil
        return assets.level_need(id)   -- native 下是 nil
end
```

其它配套：

- `src/view/sprites.lua`：`order`/`boot` 来自 `gen/data/stream.lua`；新增 `load_boot()`；
  `load()` 语义不变（全量）。
- `src/view/rig.lua`：`ensure_bundle(key)` 改成「该实体 `bundles` 列到的包全部就绪」，
  不再硬编码 `battle`；数据从 `gen/rigs/tier_<包>.lua` 按层懒加载（索引的 `tier` 字段），
  失败才退到逐实体的旧路径（→ 立绘静态兜底）。
- `src/boot/fonts.lua`：先找系统字体（zh/en 同一组带拉丁字形的 CJK 候选，与 deepfuture 同策略），
  找不到再回退 `build/fonts/NotoSansSC-Regular.ttf`（完整 Noto 源字体经 `make font` 裁剪，Web 读不到
  系统字体时走这条）；启动只导一次（中英共用），切换语言时由设置页重新 `load(lang)` + `text.init`。
- `src/ui/progress.lua`：自绘奶油圆角卡 + 胶囊进度条 + 文件计数 + 贴士轮播（PvZ 2009
  「草坪台账」风格，quad 首次绘制时建一次），不再依赖 `seedBank` / `ui_flagProgress` 切片。

## 5. 站点壳

`website/scripts/prepare-runtime.mjs` 生成分层 manifest：

```json
{ "mode": "stream",
  "boot": ["main.game", "src/...", "build/fonts/NotoSansSC-Regular.ttf", "..."],
  "tiers": [ { "name": "cards", "initial": true, "files": ["build/atlas/cards.dl"] },
             { "name": "battle_00", "initial": true,
               "files": ["build/atlas/battle_00.dl", "gen/rigs/tier_battle_00.lua"] } ] }
```

- `boot` = `GAME_ENTRIES` 里没被任何 tier 列到的文件；`mode=all` 或没有
  `build/stream_plan.json` 时全部算 boot（老流程不变）。
- **fail loud**：tier 里出现、但站点上没有的文件直接报错。这种文件既不在 boot 也不在
  tiers，运行时永远等不到（旧实现会默默 `filter` 掉，现在是构建失败）。
- `skipFile`：`gen/rigs/<Key>.lua`（逐实体骨架）不进站点——只给 `audit_rigs` /
  `anim_review` / `seam_scan` 这些离线工具用，运行时用 `gen/rigs/tier_*.lua`。
- `website/src/main.ts`：先 `await` boot → 启动 soluna → `pump()` 按 tier 顺序、并发 6 个
  fetch，**每个文件到了就写进 MEMFS**。失败重试 2 次，仍失败就跳过该层（Lua 侧会按
  `STRIKES` 降级）。后台进度只写右下角 `#hint`，不拦输入。
- **首屏加载页**（`website/index.html` 的 `#loading`）：soluna 起来之前浏览器只有一块黑画布，
  所以加载阶段先显示「游戏背景图（`public/loading/bg.webp`，由 prepare-runtime 从
  `assets/backgrounds/client/scenes/Day.webp` 拷来）+ 奶油卡片 + 胶囊进度条 + 贴士轮播」。
  进度按 boot 文件数推进，`startSoluna` 返回（运行时已出图）后整块淡出并从 DOM 摘掉；
  背景图缺失时退回草坪绿渐变，仍然不是黑屏。
- **音频不参与首屏**：`prepare-runtime` 把 `assets/audio/**` 拆成两层——`audio`（菜单曲 +
  全部音效，约 1.4MB，插在 `cards` 之后）与 `audio_bgm`（其余 8 首 BGM，约 11.2MB，排在
  最后一层）。首屏 boot 从 94 个文件 / 16.1MB 降到 **64 个 / 3.4MB**。BGM 晚到时由
  `src/audio/audio.lua` 的 `M.tick`（`App:frame` 每帧调用）隔 2s 重试接上，重试上限 30 次。
- query → env：`?pvz_stream=0&pvz_atlas_trace=1` 之类会以 `PVZ_*` 传进 `Module.ENV`。
  另外 `?pvz_stream=0` 在壳里还有一道**双保险**：直接把清单降为单层（全部进 boot、
  不预取），就算 `Module.ENV` 在某个 emscripten 版本上不生效，也不会变成「等 60s」。
  此时加载页会显示 **全部 161 个文件**（boot 64 + 各预取层 97）并标注「全量模式」——
  这是回退口径而不是拆包失效；正常（stream）口径是 64 个。
- **跨线程探针**：soluna 启动后壳写 `/__pvz_stream_probe`，Lua 在 `M.tick()` 里 2s 后
  查一次。读不到就打印告警并降级（而不是让玩家对着进度条等到 60s）。
- 就绪判定不额外造协议：Lua 侧看「文件在不在 MEMFS」，所以 JS 只要按序写入即可。
- `docker/nginx.conf`：`gzip_types` 补 `application/octet-stream`（`.lua`/`.dl` 默认不压缩，
  骨架文本压完只剩十分之一量级）；`/game/` 用 ETag 协商缓存，**注意** location 里的
  `add_header` 会覆盖 server 级响应头，COOP/COEP 必须重写一遍。

## 6. 实测数字（全量清单 453 植物 / 102 僵尸）

| 项 | 数值 |
| --- | --- |
| 改造前首屏 | 680 个文件 / **133MB**（图集 101 + 字体 20 + gen 12 + src 0.4），串行 await |
| 首屏 boot（音频拆出后） | **64 个文件 / 3.4MB**（配表 2.4 + 字体 0.74 + src 0.3 + `pvzmat.wasm`）；之前是 94 个 / 16.1MB |
| `audio` 层 | 菜单曲 + 21 个音效 / 22 个文件 / 1.41MB |
| `audio_bgm` 层 | 8 首 BGM / 8 个文件 / 11.23MB（最后一层） |
| `cards` 层 | 4 个文件 / 16.2MB（立绘 16.2；字体走 boot 里的 0.71MB 小字库） |
| `battle_00` | **4 个文件**（`.dl` + 2 页 + `tier_battle_00.lua` 7.6MB）/ 12.5MB |
| 其余 `battle_NN` | 每层 2~3 个文件 / 1.6~5.4MB |
| 全部延迟层 | **67 个文件** / 95.7MB 原始（改造前 606 个文件：555 个逐实体骨架 合并成 17 个 tier 表） |
| 首关（1018）累计 | 3 个包 / 11 个文件 ≈ 33.6MB（`battle_00` + `cards` + `battle_01`） |
| 线性推进 | 每关新增 0~5MB（只有新出现的实体所在包） |
| 直接跳最深关 | 最坏 90.7MB（stage 515，全流程累计 95.7MB） |

自绘 UI 后图集总页数从 25 页降到 19 页：`make audit-atlas` 实测 19 页 ≈ 304MB。

> 注：构建打印的「冷启动单关最多 X MB」在 clean 构建上会少算 17 个 tier 骨架表（它们由
> 紧随其后的 `make rigs` 产出，约 9MB）；重跑一次 `make assets` 就是准确值。上表的
> 33.6 / 90.7MB 是按实际文件大小（含骨架表）算的。

## 7. 小包模式与其它端（手机 / 主机）

机制是平台无关的：分包数据（`stream.lua` / `stream_plan.json`）是构建期产物，运行时只有
「文件出现了就算就绪」这一个约定。新端要做的只有三件事：

1. **打开开关**：构建期 `STREAM_MODE=stream`（默认），运行时 `PVZ_STREAM=1`（或在端侧
   配置里直接置 `M.enabled`，见 `src/boot/assets.lua`）；
2. **写一个投递器**：后台下载 → 把文件写到同样的相对路径（端上 `M.check` 换成 `io.open`
   或平台 API）；
3. **小包切分**：`make assets INITIAL_LEVELS=N` 会把「前 N 关（播放序）用到的包」
   标为 `initial = true`（`stream.lua` 的 `bundles[name].initial` 与 plan 的 `tiers[].initial`）。
   安装包只打 `boot + initial`，其余包作为更新包在后台下载。

打包形态是**显式二选一**的，默认口径（`INITIAL_LEVELS=0`）就是整包，不会把小包强加给任何端：

| 形态 | 构建 | 首包内容 | 运行时 |
| --- | --- | --- | --- |
| 整包 | `make assets rigs`（默认） | 全部文件 | `mode=stream`：文件全在本地，门控立即放行，图集懒加载；或 `STREAM_MODE=all` 彻底不分层 |
| 小包 | `make assets INITIAL_LEVELS=N && make rigs` | boot + 前 N 关用到的包 | `mode=stream` + `PVZ_STREAM=1`，更新包到位前门控挂起 |

```sh
# 整包（也是默认）
make assets rigs
(cd website && pnpm run prepare:runtime)
make stream-packs PACK=full      # 首包 = 全部文件，无更新包

# 小包（前 3 关）
make assets INITIAL_LEVELS=3 && make rigs
(cd website && pnpm run prepare:runtime)
make stream-packs PACK=small     # 首包 = boot + initial 层，其余是更新包
python3 tools/stream_pack.py --package small --files          # 喂给打包器
python3 tools/stream_pack.py --package small --update-files   # 喂给更新器
```

口径不成立时直接报错（不静默降级）：要 `PACK=small` 但 manifest 里没有 `initial` 层、
或这个构建是 `mode=all`（不分层），都会提示该用哪条命令重建。`PACK` 缺省是 `auto`，
按存在 initial 层自动推断。

注意：`INITIAL_LEVELS=N` 只是一批**标记**，不影响素材内容——所以一份构建可以同时出两种包：
`PACK=full` 忽略 initial（首包 = 全部），`PACK=small` 用它切分。只有想「完全不分层」
（启动一次 `sprites.load()`）时才需要另外跑一次 `STREAM_MODE=all` 的构建。

> “整包”也有两种交付选择：`mode=stream`（文件全在、图集按需 ensure，启动更快，
> 适用于版内已内置全部素材的安装包）与 `STREAM_MODE=all`（启动一次 `sprites.load()`，
> 与改造前完全一致）。两者 VRAM 峰值一样。

适合的形态：首包只含主菜单与前几关 → 玩家开始玩的头几分钟里后台把后续包下完 →
跳关时若目标包未到，门控照旧挂起等。

还没做的（真要做手机端时补）：

- **包级校验与断点续传**：plan 里只有 `bytes`，没有 sha256 / 版本号；更新器需要自己定
  一套（建议加 `packs: [{name, bytes, sha256, files}]`）。
- **主动请求通道**：现在是「等文件出现」，端上要能把「本关缺哪些包」变成下载队列，
  得给 Lua 一个 `assets.request(bundle)` 钩子（默认空实现）。
- **VRAM**：手机端真正的坑是 304MB 常驻且无卸载，下载层解决不了。

## 8. 验证状态

已在本仓库内跑过：

- `make test`（含 `tests/stream.lua`：门控状态机 + 降级计数 + 297 关实体分包覆盖 + tier 表可加载；
  `tests/ui.lua`：胶囊/圆角矩形的逐行几何与进度条档位；`tests/audio.lua`：BGM 晚到重试）
- `make verify-levels`（297 关 532665 tick）
- `make audit-content` / `audit-visuals` / `audit-atlas` / `audit-stream` / `audit-rigs`
- `make assets` / `make rigs` 可重放；`STREAM_MODE=all` 与 `INITIAL_LEVELS=N` 两种构建
  都验证过（`mode`/`initial` 落进两份产物）

**仍需要在带浏览器/引擎的机器上确认**（本沙箱无 node/emcc/GPU；加载页已用 headless chromium
截图确认，游戏内 HUD 是用真 Hud/Progress 代码离线渲染核对的）：

1. 主线程 `FS.writeFile` 追加的文件，Lua worker 下一帧能读到。这是整个方案的前提；
   现在有自动诊断：控制台出现 `[assets] 跨线程写入可见，运行期预取可用` 即通过，出现
   `读不到启动后写入的文件` 则会降级（退回「缺资源模式」而不是白屏）。
   若不可见，退回「启动前分批 await」的保守形态（收益减半但仍有效）。
2. 运行期（非启动期）`load_sprites` 在战斗场景里的耗时与正确性：
   `?pvz_atlas_trace=1` 看每包 `[ATLAS] ... sprites` 与秒数。
3. DevTools Network 实测首屏字节与后台预取顺序（目标：进主菜单不下载任何 `battle_*`；
   进入首关时看到的是 4 个 `battle_00` 文件而不是 400+ 个）。
4. 进度条/面板视觉（`src/ui/theme.lua`）与 `?pvz_stream=0` 的一致性；
   胶囊/圆角几何已有 `tests/ui.lua` 锁住（逐行覆盖、上下/左右对称、进度条档位）。

## 9. 回退与灰度

- 构建期：`make assets STREAM_MODE=all` → 启动全量（Lua 也走 `sprites.load()`）。
- 运行期：`?pvz_stream=0`（或 native 的 `PVZ_STREAM=0`）→ 不回包，只载全部图集。
  Web 上这会把全部 161 个文件塞进首屏（加载页会写明「全量模式」），耗时与改造前一致；
  验证完记得把 query 去掉。
- 站点侧：删掉 `build/stream_plan.json` 再跑 prepare-runtime，就退回单层 manifest。
- `PVZ_ATLAS_ONLY=<包名>`：只载一个包，排查「缺图/隐形」是哪一层的问题。

## 10. 已知限制 / 下一步

- **预取没有优先级通道**：`pump` 严格按层序 / 文件序下，门控等的那几个文件可能排在队尾。
  现在靠「层内只剩 2~4 个文件」把影响压小（首关只需等 `battle_00` 的 4 个文件）；
  真要插队需要 Lua → JS 的请求通道（或把「现在要什么」写成 MEMFS 文件由壳轮询）。
- VRAM 只增不减：玩遍全流程仍约 304MB，浏览器显存紧张时只能靠引擎加卸载 API 解决。
- 跳到很后面的关卡要下的包按并集算（最坏 96MB），UI 可以再做「本关需下载 X MB」提示
  （`stream.lua` 已带每包 `bytes`）。
- 首屏降到约 3.4MB：字体子集化后 0.71MB（完整 Noto 源字体只在构建机/仓库里，
  不进 runtime），剩下主要是配表与 `src/`。音频里 11.2MB 的 BGM 仍然后台全量下载；
  再往下压需要「场景→曲子→文件」的按需投递通道（Lua 侧 `SCENE_BGM` 已经知道答案）。
- 缓存还是纯 ETag 协商：二次进入会发 94 个条件请求。要压到 0 RTT 得给文件名加内容哈希。
