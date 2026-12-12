# 机制落地清单

给开新会话用的交接口径：哪些机制已经实现、哪些还没、真值在哪、怎么验收。
**维护方式**：落地一条就从「未落地」挪到「已落地」并补测试；数据口径变了先改
`tools/gen_data.py`，不要手改 `gen/`。

## 1. 真值与入口

| 层 | 位置 | 内容 |
| --- | --- | --- |
| 原始文本 | `data/pvzrh/4.1/{plants,zombies,client-levels}.json` | `mechanics` / `planting` / `environment` / `waterForm` / `tags` / `kinds` / `damageArea` / `targetRange` / `speed` |
| 客户端数值 | `data/client/*-stats.json`、`stages.json` | `layer` / `cost` / `cd` / `hp` / `armor` / `waterForm` / `summonLevel` / `summonWeight` / 关卡字段 |
| 生成物 | `tools/gen_data.py` → `gen/data/*.lua` | 唯一运行时数据源；`gen/` 是生成物（gitignore） |
| 投影 | `src/battle/units.lua` | `archetype`、`water/ground/soil/air/stack/dense`、`water_form`、`shooter/vault` |
| 判定 | `src/battle/world.lua` | 种植、刷怪、选行、爆炸、弹道、啃咬、胜负、IZ |
| 关卡合成 | `src/modes/build.lua` | 波次、血量倍率、速度加成、传送带、预置、IZ |
| 回归 | `tests/planting.lua`、`tests/zombies.lua`、`tests/modes.lua`、`tests/levels.lua` | 种植/僵尸地形/整局模拟/297 关冒烟 |

## 2. 已落地

| 机制 | 入口 | 回归 |
| --- | --- | --- |
| 关卡合成（波次/`firstWaveCountdown`/`nextWaveInterval`/血量倍率/速度加成/传送带/预置/卡槽/IZ 红线/掉落阳光） | `src/modes/build.lua` | `tests/modes.lua` |
| 种植地形：水路/坚实地面/厚实土壤/空中/可叠种 | `units.lua` + `world.can_plant` | `tests/planting.lua` |
| 承托层与叠层：睡莲/花盆、南瓜、同层每格一株 | `world.plant` / `place_preplant` | `tests/planting.lua` |
| 合理密植（小喷菇家族每格 3 株） | `world.can_plant`（`DENSE_MAX`） | `tests/planting.lua` |
| 僵尸地形：水路僵尸只进水行、地面僵尸可涉水 | `world.pick_zombie_row` / `can_place_zombie` | `tests/zombies.lua` |
| 泳圈形态（普僵/路障/铁桶下水换 `*Duck`，按 `in_water` 播 `swim`/`attack_water`/`drowning`） | `world.spawn_zombie` + `Actors.state_for` | `tests/zombies.lua` / `tests/scenes.lua` / `tests/stream.lua` |
| 战斗骨架：射手/生产/爆发/墙/载具/辅助 | `units.archetype_of` + `world` | `tests/modes.lua` |
| 雪豆减速、冲刺翻越、植物僵尸开火、割草机、胜负 | `world` | `tests/run.lua` |
| IZ 玩法（放僵尸、红线、啃植物换阳光） | `world` `mode=iz` | `tests/modes.lua` |
| 存档、设置、音效/BGM、Web 资源分层、SDF 圆角 UI | `src/save.lua` / `src/scenes` / `src/audio` | `make test` / `make verify` |

## 3. 未落地

### P0：影响正确性/手感

1. **一次性植物被统一成矩形爆炸**。`units.archetype_of` 把「爆发 + 间隔 0」全部判成
   `instant`，`world.explode` 统一按 1.5 格矩形、`explode` 伤害结算。**约 78 株**走这条路径，
   语义全丢：大嘴花（应吞噬单体）、缠绕海草（应拉下水）、窝瓜（应单体秒杀）、土豆雷
   （应待机武装）、寒冰菇（应全场冻结，现在因无伤害被归到 `support`，等于没效果）。
   建议：`def` 增 `effect`（`bomb/freeze/chew/squash/pull/mine`）并在 `world` 分派；
   验收用例覆盖每种效果。
2. **投手/溅射/穿透/多向弹道缺失**。西瓜/卷心菜/玉米/大喷菇/忧郁菇当前全是直线单发豌豆
   （`bullet=pea`），三线射手只打一行。数据已有 `damageArea` / `targetRange` / `tags=输出`。
3. **植物 tag 未消费**：`磁力 58`、`魅惑 34`、`召唤 19`、`反伤 14`、`治疗 13`、`亡语 46`、
   `战吼 23`、`大招 36`、`防空 37`、`控制 155`。`units.lua` 目前只读
   `输出/爆发/载具/防御/守护`。
4. **僵尸 tag 未消费**：`召唤 35`、`亡语 34`、`玩偶匣爆炸 15`、`樱桃爆炸 10`、`暴怒 14`、
   `沉默 7`；目前只读 `植物僵尸/冲刺`。
5. **蘑菇睡眠与咖啡豆**：没有 sleep/nocturnal 系统，`CoffeeBean` 是 `support` 空转；
   夜间蘑菇不睡、白天不醒。

### P1：交互与格子

6. **铲子没有 UI 入口**：`Host.apply_cmd` 支持 `k="shovel"`，`battle.lua`/`hud.lua` 没有按钮。
7. **手套**：`build.lua` 解析了 `glove_cd`，无人消费。
8. **墓地/墓碑吞噬者、弹坑、冰道/刮刮乐**：没有格子模型（`can_plant` 注释已列明）。
9. **升级植物叠底座**（双发→机枪、地刺→地刺王…）和**玉米炮占两格**未做。
10. **关卡类型与 tips**：`levelType` 171 关为空、125 关为 0、1 关为 11，297 关全部按普通
    波次关跑；`build.lua` 存了 `tips` 但没有 UI 展示。

### P2：元游戏与联机

11. **图鉴/商店/禅境花园/成就**：`src/scenes` 只有 `main_menu` / `level_select` / `settings` /
    `battle`。
12. **联机**：`src/net/`（lockstep/match/ws）与 `Host` 合作规则在，`tests/match` 有双端回归，
    但菜单和战斗场景没有对战入口，`data/client/menu-match.json` 未被消费。
13. **表现层**：泳圈形态的水中状态（`swim`/`attack_water`/`drowning`）已接；其他形态的动画/音效细节按需补。

## 4. 明确不做

- **屋顶强制花盆**：56 张屋顶关里 35 张卡池不带花盆、143 处预置直接落裸格，硬加会让关卡无解。
- **水路植物不能垫睡莲**：本作数据与既有用例都允许。
- **合理密植**：已落地（每格 3 株），无需再排。

## 5. 新会话开工清单

```sh
make setup-dev          # 幂等初始化（Linux glibc < 2.38 加 ARGS="--skip-engine"）
make test               # 纯 Lua 门禁（含 tests/planting.lua、tests/zombies.lua）
make verify-levels      # 297 关构建 + 1800 tick
make verify             # 交付前全量（含 audits / test-match）
```

阅读顺序：`src/battle/units.lua` → `src/battle/world.lua` → `src/modes/build.lua` →
对应 `tests/*.lua`。一次只动一条机制，先写能在旧代码上复现的用例，再改实现。

已知噪音：`tests/save.lua` 的存档固定在 `/tmp/pvz-save-test.json`，两份 `make test`
重叠跑会互删存档导致「回读 cleared」失败；串行重跑即可，不要改断言。
