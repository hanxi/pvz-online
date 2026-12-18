# Web 资源分层（边玩边下）

Web 首屏加载主菜单所用场景的缩略图。菜单预取卡面、菜单音频和选关列表首关的素材，其它素材由场景请求。
Android 使用同一份分包清单，从 APK 按场景装包。这样主菜单的字形纹理可以先上传，
避免启动时和全部战斗图集争用临时显存。
两条硬约束（机制见 [engine-notes.md](engine-notes.md) 第 5 节）：

- **图集不能卸载**。页只增不减，全量构建的图集显存预算约 352MB。
- **`load_sprites` 会重排并整页重传最后一页**：只在进关/进选关前装，不在战斗中途补包。

分包几乎不额外吃显存：引擎往最后一页填空，装不下才新开页；`tools/atlas_plan.py`
按包序累积装箱估算页数，不是「包数 × 16MB」。

## 开关

构建期 `tools/atlas_plan.py` 把交付模式写进 `gen/data/stream.lua` 与
`build/stream_plan.json`（`make audit-stream` 交叉校验）：

- `mode = "stream"`（默认）：启动只拿 boot，其余按需 + 后台预取。
- `mode = "all"`（`make assets STREAM_MODE=all`）：启动拿全部，Lua 直接 `sprites.load()`。

运行时（`src/boot/assets.lua`）优先级：

```lua
M.mode = (gen/data/stream.lua).mode
M.enabled = M.mode == "stream"
        and os.getenv("PVZ_STREAM") ~= "0"
        and (os.getenv("PVZ_STREAM") == "1"
             or soluna.platform == "wasm" or soluna.platform == "android")
```

- 桌面默认关（`src/main.lua` 走 `sprites.load()`）。
- Web 默认开启流式加载，`sprites.load_boot()` 在首屏装入 `menu` 缩略图包。
- Android 默认开，启动不载战斗图集，切换场景时直接检查 APK 里的文件。
- `PVZ_STREAM=0` 强制全量；`=1` 在其它端强制开。
- `PVZ_STREAM_TIMEOUT=N`（默认 60s）、`STRIKES=N`（默认 2）、`STRICT=1`（永不降级）。

Web 端的开关分两类：

- 站点壳自己消费的 query：`?pvz_ss=`（超采样倍数）、`?pvz_stream=0`（把清单撑成全量，
  见 `main.ts` 的 `forcedFull`）。这两个不依赖 Lua 的 `getenv`。
- 其余 `PVZ_*`（如 `PVZ_ATLAS_TRACE`）：`main.ts` 会把 query 写进 `Module.ENV`，但当前
  构建的 emcc 没有 `-s ENV` 支持，glue 里的 `getenv` 读不到，**只有 native 生效**。
  要在浏览器里用这些开关，得先给 wasm 加上 `-s ENV`。

## 构建侧

`tools/atlas_plan.py` 的产物：

| 产物 | 内容 |
| --- | --- |
| `build/atlas/<包>.dl` + 页图 | menu、cards 与 battle_NN 图集 |
| `gen/data/atlas.lua` | `name -> { bundle, w, h }` |
| `gen/data/stream.lua` | mode、包顺序、每包文件/字节、`initial`、实体→包、场景→包 |
| `build/stream_plan.json` | 同一份数据的 JSON（站点壳消费） |
| `build/atlas/entity_bundles.json` | 实体→包（`export_rig` 用） |
| `gen/rigs/tier_<包>.lua` | 该包全部骨架的聚合表 |

分包规则：

1. `menu` 收录 5 张冒险场景的缩略图，长边上限为 560px，下载约 1.4MB。该包列在 `stream.lua` 的 `boot` 中，站点根据 `stream_plan.json` 的延迟包列表将它归入首屏。
2. `cards` 集中存放卡面立绘；菜单控件、选关、HUD 和进度条由主题模块绘制。
3. 弹道、粒子、阳光、割草机与清洁车等通用素材进 `battle_00`（约 12.6MB，含 19 张场景背景中首用的那张与骨架聚合表）。
   两套道具骨架（`LawnMower` / `PoolCleaner`）挂在清单的 `props` 段，`atlas_plan` 会随 `fx` 一起先塞进这个包——
   落进 `battle_extra` 就永远不会下载，泳池关的清洁车会退化成单图兜底。
4. 其余部件按「冒险 205 关 → IZ 92 关」播放序**首次使用**进当时的包，
   每包约 1 页原始像素；同一实体的部件整组进同一包。
5. 无关卡引用的素材进 `battle_extra`（正常流程不下载）。
6. 每个 `sid` 只归属一个包；共享部件会让实体跨包，所以 `entities[id].bundles` 是列表。

顺序先把冒险放前面：玩家顺着玩时每关新增的包最少。

## 运行时门控

| 接口 | 作用 |
| --- | --- |
| `M.level_need(stage_id)` | `common` + `cards` + 实体所在包与骨架表 + 场景背景包 |
| `M.hub_need()` | 选关页只等 `cards` |
| `M.ready(path)` | 文件是否存在并缓存结果，Android 用能访问 APK 的 `soluna.file.exist` |
| `M.gate(need)` | 有缺文件返回挂起门，否则 nil |
| `Gate:update(dt)` | `waiting` / `ready` / `timeout`；每 `M.poll`（默认 6）帧查一次 |
| `M.install(need)` | `sprites.ensure` 只装清单和页图齐备的包，另按需 `fonts.ensure` |
| `M.note_timeout()` | 连续 `strikes` 次超时才降级 |
| `M.tick()` | 启动 2s 后检查站点壳写的跨线程探针 |

`src/app.lua`：`App:switch` 先问场景 `preload()`；需要等就挂起并画进度条。
装包与 `enter` 都在 `App:gate_frame` 里，**不在输入回调里**——`install` 的
`load_sprites` 会让出，回调里让出会让主循环跑到还没 `enter` 的场景帧（nil 字段）。
`pending` / `entering` / `settle` 期间丢弃输入；装包后隔一帧再 `enter`
（图集页上传发生在下一帧开头）。回归在 `tests/app.lua`。

超时或全局降级时仍可进入场景。未下载齐备的图集包留到下次进场景时装载，
晚到的骨架聚合表也能继续加载。回归在 `tests/stream.lua`。

## 站点壳

`platform/web/scripts/prepare-runtime.mjs` 生成分层 manifest：

```json
{ "mode": "stream",
  "boot": ["main.game"],
  "tiers": [{ "name": "cards", "initial": true, "files": ["build/atlas/cards.dl"] }],
  "urls": { "main.game": "content/text/<哈希>/main.game",
            "build/atlas/cards.dl": "content/text/<哈希>/build/atlas/cards.dl" },
  "runtime": "runtime/<哈希>/" }
```

- `boot` = `GAME_ENTRIES` 里没被任何 tier 列到的文件；`mode=all` 或没有
  `build/stream_plan.json` 时全部算 boot。
- **fail loud**：tier 里出现、站点却没有的文件直接报错，不静默过滤
  （否则运行时永远等不到）。
- `skipFile`：逐实体 `gen/rigs/<Key>.lua` 不进站点；运行时用 `tier_*.lua`。
- `main.ts` 等 boot 后启动 Soluna。`AssetLoader` 接收 Lua 发出的 `[ASSET-NEED]` /
  `[ASSET-PREFETCH]`，只接受清单内的延迟文件，合并重复请求。并发上限 6，场景需求优先于
  排队中的预取，文件到齐就写入 MEMFS。单个文件最多重试 2 次，后续进场时仍可重新请求失败文件。
- 首屏加载页（`platform/web/index.html` 的 `#loading`）：背景图 + 奶油卡片 + 胶囊进度条 +
  贴士；soluna 出图后淡出。背景缺失退回草坪绿。
- 音频拆两层：`audio`（菜单曲 + 21 个音效，约 1.4MB，插在 cards 之后）与
  `audio_bgm`（其余 8 首，约 11.2MB，选曲时按首请求）。BGM 晚到时
  `src/audio/audio.lua` 的 `tick` 隔 2s 重试试播；整份 `sounds.dl` 未就绪时隔 5s
  重试 `load_sounds`。两者都按 600s 时间窗等（弱网下大包要下几分钟），超窗才放弃；
  放弃后玩家再切场景要曲会重开一轮窗口。
- `?pvz_stream=0` 在壳里还有双保险：直接把清单降为单层，全部进 boot。
- 跨线程探针：soluna 启动后壳写 `/__pvz_stream_probe`，Lua 2s 后查一次；
  读不到就降级，不让玩家等到 60s。
- 就绪判定只看「文件在不在 MEMFS」，不额外造协议。
- `urls` 把游戏内路径映射到按文件内容版本化的 HTTP URL，运行时目录整组版本化供
  Worker 同目录加载。Docker 和 Cloudflare 给版本化链接设置一年 `immutable`，试玩页和游戏清单
  设置 `no-store`。`--dev` 每次读取工作区的同名路径，缺少的产物通过清单使用镜像内的版本化 URL。

## 本地构建与传输量

| 项 | 数值 |
| --- | --- |
| 游戏文件总计 | 186 个 / 约 115MB（磁盘大小） |
| boot | 87 个 / 约 3.7MB（配表 + 字体 + src + pvzmat.wasm，磁盘大小） |
| 延迟层 | 图集与音频共 99 个文件 / 约 111MB（磁盘大小） |
| `cards` | 4 个文件 / 16.5MB |
| `battle_00` | 4 个文件 / 约 12.6MB（含 `tier_battle_00.lua` 约 7.7MB） |
| 选关首关（100093） | `cards`、`battle_00`、`battle_01`、`battle_04`、`battle_08` |
| Chromium 首次停在菜单 | `/game/` 共 127 次请求，压缩后约 38MB |
| Chromium 普通刷新 | `/game/` 只有清单访问网络 |
| 图集总量 | 21 个包 / 23 页 / 约 368MB VRAM |

## 小包与其它端

机制与平台无关：分包数据是构建期产物，运行时只认「文件存在」。

1. 打开开关：构建期 `STREAM_MODE=stream`，运行时 `PVZ_STREAM=1`（或端侧直接置
   `M.enabled`）。
2. 写投递器：后台下载并写到同样的相对路径（端上把 `M.check` 换成 `io.open`）。
3. 小包切分：`make assets INITIAL_LEVELS=N` 把前 N 关用到的包标 `initial`；
   安装包只打 `boot + initial`，其余作为更新包。

```sh
# 整包（默认）
make assets rigs
(cd website && pnpm run prepare:runtime)
make stream-packs PACK=full

# 小包（前 3 关）
make assets INITIAL_LEVELS=3 && make rigs
(cd website && pnpm run prepare:runtime)
make stream-packs PACK=small
```

`INITIAL_LEVELS` 只写标记、不改素材，所以一份构建可同时出整包与小包；
只有想「完全不分层」才需要 `STREAM_MODE=all`。口径不成立时 `stream_pack.py` 直接报错。

## 回退与限制

- 构建期：`make assets STREAM_MODE=all` → 启动全量。
- 运行期：`?pvz_stream=0`（native `PVZ_STREAM=0`）→ 单层清单。
- 站点侧：删掉 `build/stream_plan.json` 再跑 prepare-runtime → 单层 manifest。
- `PVZ_ATLAS_ONLY=<包>`：只载一个包，排查缺图是哪一层。

哈希用于生成缓存 URL。每次构建的静态站点只包含该次构建的文件，打开旧页面跨版本继续
选关时，遇到旧资源路径 404 可以刷新获取新清单。
