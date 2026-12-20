# 机制落地清单

给开新会话用的交接口径：哪些机制已经实现、哪些还没、真值在哪、怎么验收。
**维护方式**：落地一条就从「未落地」挪到「已落地」并补测试；数据口径变了先改
`tools/gen_data.py`，不要手改 `gen/`。

本页的勾选记录 Lua 项目已具备的行为。与融合版 4.1 比对时，使用
[APK 取证与验收规则](fusion-4.1-rules.md)和[逐关排查表](fusion-4.1-level-audit.md)。
冒险的运行入口、验收范围和留待核对的差异见[冒险模式交接](adventure-handoff.md)。

## 1. 真值与入口

| 层 | 位置 | 内容 |
| --- | --- | --- |
| 原始文本 | `data/pvzrh/4.1/{plants,zombies,client-levels}.json` | `mechanics` / `planting` / `environment` / `waterForm` / `tags` / `kinds` / `damageArea` / `targetRange` / `speed` |
| 客户端数值 | `data/client/*-stats.json`、`stages.json` | `layer` / `cost` / `cd` / `hp` / `armor` / `waterForm` / `summonLevel` / `summonWeight` / 关卡字段 |
| 生成物 | `tools/gen_data.py` → `gen/data/*.lua` | 唯一运行时数据源；`gen/` 是 生成物（gitignore）；诸神图鉴/路线为 `gen/data/god.lua`（来源 `data/client/shooting-almanac.json`） |
| 投影 | `src/battle/units.lua` | `archetype`、`water/ground/soil/air/stack/dense`、`water_form`、`shooter/vault` |
| 判定 | `src/battle/world.lua` | 种植、刷怪、选行、爆炸、弹道、啃咬、胜负、IZ |
| 关卡合成 | `src/modes/build.lua` | 波次、生命与速度倍率、传送带、预置、IZ |
| 回归 | `tests/planting.lua`、`tests/zombies.lua`、`tests/modes.lua`、`tests/levels.lua`、`tests/interaction.lua`、`tests/meta.lua`、`tests/match_scene.lua` | 种植/僵尸地形/整局模拟/297 关冒烟/交互与元游戏/联机场景 |

## 2. 已落地

| 机制 | 入口 | 回归 |
| --- | --- | --- |
| 关卡合成（`firstWaveCountdown`/`nextWaveInterval`/候选僵尸/生命与速度倍率/传送带卡池/初始阳光/预置） | `src/modes/build.lua` | `tests/modes.lua` / `tests/levels.lua` |
| Explore 出怪（难度 2 预算和种子抽样、按当前波血量提前出波、整十波警报与延迟） | `src/modes/build.lua` / `world.update_waves` | `tests/modes.lua` |
| 种植地形：水路/坚实地面/厚实土壤/空中/可叠种 | `units.lua` + `world.can_plant` | `tests/planting.lua` |
| 承托层与叠层：睡莲/花盆、南瓜、同层每格一株 | `world.plant` / `place_preplant` | `tests/planting.lua` |
| 合理密植（小喷菇家族每格 3 株） | `world.can_plant`（`DENSE_MAX`） | `tests/planting.lua` |
| 常规波次先按派兵计数和清理车保护抽行，再按地形和僵尸种类重选。IZ 保留独立的放置地形检查 | `world.pick_wave_row` / `can_place_zombie` | `tests/modes.lua` / `tests/zombies.lua` |
| 泳圈形态（普僵/路障/铁桶下水换 `*Duck`，按 `in_water` 播 `swim`/`attack_water`/`drowning`） | `world.spawn_zombie` + `Actors.state_for` | `tests/zombies.lua` / `tests/scenes.lua` / `tests/stream.lua` |
| 战斗骨架：射手/生产/爆发/墙/载具/辅助 | `units.archetype_of` + `world` | `tests/modes.lua` |
| 冰豆寒冷/冻结值（10s 移动与攻速减半；10 点/发，满 100 冻 4s、上限逐次 +100 最高 1000、解冻清零；触发冻结的冰豆当次伤害即乘 4） | `world` 的 `apply_cold` / `add_freeze_value` / `projectile_damage` | `tests/mechanics_cold.lua` |
| 冲刺翻越、植物僵尸开火、清理车同行碰撞及失守 | `world` | `tests/run.lua` / `tests/interaction.lua` |
| IZ 玩法（红线落点、逐口啃脑子、按枚掉落与拾取阳光） | `world` `mode=iz` | `tests/modes.lua` / `tests/zombies.lua` |
| 冒险 45 关（主副卡、双奖励、肥料、锤子、升级、泳池、传送带、雾夜、防空、磁力连线、屋顶斜坡与花盆、金咖啡豆、读档接续、后续周目随机锁卡） | `src/modes/adventure.lua` / `src/scenes/seed_select.lua` / `src/save.lua` | `tests/scenes.lua` / `tests/stream.lua` |
| 难度 5 的末波按冒险周目追加增援，沿用末波警报、派兵及清场判定 | `src/modes/build.lua` / `src/battle/world.lua` | `tests/modes.lua` |
| 武装巨人重碾、每次砸击召唤同排小鬼、半血投出机械保龄球及控制抗性 | `world.update_zombies` / `world.update_armored_ball` | `tests/interaction.lua` |
| 雪橇车致命扎胎延迟 2 秒结算，火线提前引爆，舞王冰车亡语按阵营判定 | `world.puncture_vehicle` / `world.jalapeno_fire` / `world.summon_deathrattle` | `tests/interaction.lua` / `tests/modes.lua` |
| 樱桃机枪读报的二类防具、破报免伤、啃咬提速和四连发 | `world.paper_body_protected` / `world.update_gatling_paper` | `tests/mechanics_projectiles.lua` |
| 普通及寒冰机枪僵尸的连发、低速退出、冰豆的攻击冻结与已冻结目标伤害 | `world.update_zombie_pea_burst` / `world.update_projectiles` | `tests/mechanics_projectiles.lua` |
| 超时空豌豆僵尸的射击、四次起手召唤、反弹弹传送及领袖伤害 | `world.update_chrono_shot` / `world.update_projectiles` / `world.update_zombies` | `tests/mechanics_projectiles.lua` |
| 超时空豌豆植物的出弹与传送、超时空射手及撑杆的碎片掉落、拾取和有序融合 | `world.hit_portal_pea` / `world.equipment_target` / `world.plant_fusion` | `tests/mechanics_projectiles.lua` / `tests/stream.lua` |
| 超时空西瓜满额溅射和传送扩散、超时空毁灭菇的爆圈及累计传送、超时空坚果的韧性回溯和免伤 | `world.update_lob_flight` / `world.trigger_instant` / `world.update_plants` | `tests/mechanics_projectiles.lua` / `tests/mechanics_instant.lua` |
| 超时空玉米的弹种抽样与投掷、黑洞同行减速、坍缩伤害及传送累计 | `world.update_lob_flight` / `world.update_portal_holes` / `world.update_portal_hole_speed` | `tests/mechanics_projectiles.lua` |
| 扶梯放置和磁力移除、投篮和蹦极、保护伞拦截、机械保龄球三色亡语、滚动球拦弹与碎片融合、瓜跳蓄力 | `src/battle/world.lua` | `tests/interaction.lua` / `tests/scenes.lua` |
| 套娃第一层护甲剥落后换形，换形保留位置与所属波次 | `world` 的伤害结算 / `Actors:zombie_actor` / `assets.level_need` | `tests/mechanics_projectiles.lua` / `tests/stream.lua` |
| 一次性植物效果族（80 株，包括整行、全场、冻结、吞噬、跳砸和地雷） | `traits.lua` + `world.trigger_instant` / `update_effect_plant` | `tests/mechanics_instant.lua` / `make audit-mechanics` |
| 诸神：进化（难度/进程、开局选卡、奖励窗品质/保底/刷新、升级与待复活、招募/专家邀请、护盾与复活、力量/速度/弹道/质变/诅咒、业火/木桩、独立炼狱、诸神币结算、图鉴购买、无尽换位面） | `src/modes/god.lua` / `src/battle/god_run.lua` / `src/scenes/{travel,god_select,god_almanac,battle}.lua` / `src/save.lua` | `tests/god.lua` / `tests/god_scene.lua` |
| 莲花云杉留场蓄能，达到 5 层发射等级 1 冰弹，消耗蓄能治疗；超级小松炉按 3 秒周期提供充能 | `world.update_lotus_spruce` / `world.update_furnace` | `tests/mechanics_cold.lua` |
| 雪枪僵尸的白雪球射击、直击伤害、攻击冻结、松炉减时与莲花云杉蓄能 | `world.update_snow_gun` / `world.update_snowball` | `tests/mechanics_cold.lua` |
| 小雪兽与小沙兽翻滚、按当前韧性撞击、受击闪避、穿过植物和抗冻 | `world.mini_roller_contact` / `world.update_zombies` | `tests/mechanics_cold.lua` |
| 弹道族（pea/snow/lob/fume/star/multi/split/homing/spike/cannon） | `traits.lua` + `world.fire_projectile` / `update_projectiles` | `tests/mechanics_projectiles.lua` |
| 植物 tag：磁力/魅惑/召唤/反伤/治疗/亡语/战吼/大招/防空/控制 | `traits.lua` + `units.lua` + `world` | `tests/mechanics_tags.lua` |
| 僵尸 tag：铁器/召唤/亡语/玩偶匣/樱桃爆炸/暴怒/沉默 | `traits.lua` + `units.lua` + `world` | `tests/mechanics_tags.lua` |
| 蘑菇睡眠与咖啡豆（白天睡、夜间醒、咖啡豆只唤醒同格） | `world.plant` / `world.update_plants` | `tests/mechanics_sleep.lua` |
| 自动拾取阳光（设置开关，World 内结算保证回放一致） | `src/scenes/settings.lua` + `world.auto_sun` | `tests/mechanics_instant.lua` |
| 原版卡片冷却三档（fast 7.5s / slow 30s / very slow 50s） | `rules.lua` 的 `CLASSIC_RECHARGE` | `tests/mechanics_instant.lua` |
| 顶栏卡牌冷却遮罩按已充能进度从底部往上长 | `hud.cooldown_mask_step` + `hud.draw_top` | `tests/ui.lua` |
| 樱桃炸弹融到多数植物上时跳过引信立即爆炸，向日葵/毁灭菇除外 | `world.cherry_fusion_blast` | `tests/mechanics_instant.lua` |
| IZ 关时停：左下按钮或 3 键把战场降到 1/4 速度，便于连续放僵尸 | `battle.simulation_dt` / `battle.toggle_time_stop` | `tests/scenes.lua` |
| 铁门僵尸啃咬途中被打掉门，退出攻击后按慢走第 6 帧/快走第 7.5 帧恢复卸门步态 | `world.advance_zombie_stride` | `tests/zombies.lua` |
| 教练读报给同行跳跃撑杆 0.5 / 发怒 1.125 单位的左推速度，多教练取最大值不叠加 | `world.update_pole_jump` / `world.step_zombie_physics` | `tests/mechanics_tags.lua` |
| 撑杆落地（含受阻）发出掉杆事件：断杆平躺在落点草坪 0.1 秒后消失，失杆骨架隐藏手中杆件 | `world.update_pole_jump` / `battle.pole_drops` / `actors.HIDE_POLE` | `tests/mechanics_tags.lua` |
| 铲子 UI 与命令 | `hud.lua` / `battle.lua` / `host.apply_cmd`，图标用 APK 的 `Shovel.png`（`assets/fx/shovel`） | `tests/interaction.lua` / `tests/scenes.lua` / `tests/host.lua` |
| 手套移动（两次点击选源和目标，保留韧性与叠层），移动浮空植物、花盆或睡莲按基础冷却的 1/3 等待，未填 `gloveCD` 默认 10 秒，IZ 隐藏 | `world.can_move_plant` / `move_plant` + `battle.lua`，图标用 APK 的 `glove.png`（`assets/fx/glove`） | `tests/interaction.lua` / `tests/scenes.lua` |
| 格子特性：永久墓碑（吞噬者、冒险末旗出怪）、弹坑、冰道 | `build.plan_graves` / `world.feature_*` / `world.spawn_wave` | `tests/interaction.lua` / `tests/scenes.lua` / `make verify-levels` |
| 熔岩海滩：十格随机布局、每秒伤害、花盆保护、火系和浮空免伤 | `build.plan` / `world.update_lava` | `tests/interaction.lua` / `make verify-levels` |
| 升级叠种（`gen/data/evolve.lua`，保留底座链） | `gen_data.gen_evolve` + `world.can_plant` / `plant` | `tests/interaction.lua` |
| 两格加农炮（占位与铲除同步，冒险中融合两株玉米投手并手动瞄准） | `traits.span` + `world.span_cells` | `tests/interaction.lua` |
| 关卡 tips 富文本分页与 `levelType=11` 教程 | `src/ui/tips.lua` + `battle.lua` | `tests/ui.lua` / `tests/scenes.lua` |
| 存档 v2：金币/库存/花园/成就/tips/统计/冒险进度（旧档可读） | `src/save.lua` | `tests/meta.lua` / `tests/save.lua` / `tests/scenes.lua` |
| Web 存档持久化：`save.json` 镜像到 localStorage（启动前回灌、`[SAVE-OK]` 回写、切后台兜底）；设置页可清除进度（保留语言/音量） | `platform/web/src/save.ts` + `src/save.lua` 的 `clear_progress` | `tests/save.lua` / `tests/scenes.lua` |
| 图鉴（双页签/分页/tag 筛选）与商店（金币购买） | `src/scenes/almanac.lua` / `shop.lua` | `tests/scenes.lua` / `tests/meta.lua` |
| 禅境花园（浇水/施肥/除草/收获，状态落盘） | `src/meta/garden.lua` + `scenes/garden.lua` | `tests/meta.lua` / `tests/scenes.lua` |
| 成就（8 条谓词、进度、手动领取） | `src/data/achievements.lua` + `scenes/achievements.lua` | `tests/meta.lua` / `tests/scenes.lua` |
| 联机页（房间码/状态机/装饰）与战斗接入（seed/slot/coop/卡帧提示/断线收尾） | `src/scenes/match.lua` + `battle.lua` + `net/match.lua` | `tests/match_scene.lua` / `make test-match` |
| 表现层新事件（freeze/chew/pull/charm/upgrade/melon/spike）与魅惑镜像/飞行抬高 | `battle.fx_from_event` + `actors.lua` | `tests/scenes.lua` |
| 产出型阳光弹道（从格心向上弹出、重力回落、落到格子地面线定住；客户端 `CoinSun` 常量） | `world.spawn_plant_sun` / `update_suns` + `rules.sun_pop_*` | `tests/mechanics_instant.lua` |
| 存档、设置、音效/BGM、Web 资源分层、SDF 圆角 UI | `src/save.lua` / `src/scenes` / `src/audio` | `make test` / `make verify` |

## 3. 未落地

### P0：影响正确性/手感

P0 五项已落地，入口与回归见 §2；`make audit-mechanics` 会拦住未分类的一次性植物、
未消费的 tag 和 world 缺少分派的效果/弹道族。

### P1/P2：已收口

铲子/手套、墓碑/弹坑/冰道、升级叠种、两格炮、tips、存档 v2、图鉴/商店/花园/成就、
联机页与战斗接入、表现层新事件均已落地（见 §2）。联机房间服协议与双端 300 帧
哈希一致仍由 `make test-match` 覆盖；场景侧用假 Match 覆盖状态机与收尾。

### 仍缺（有意识不做或有外部依赖）

- **光照/塔防 tag**：`EXPLICIT_NOOP` 白名单，当前没有光照/塔防系统，不伪造数值。
- **刮刮乐**：只有玩法标签，没有关卡/格子数据，按明确不做处理。
- **冻结/魅惑的着色细节**：骨架绘制层没有 tint 接口；寒冰状态用 `battle.lua` 的低温/冰块状态罩表达（不改骨架颜色），魅惑用镜像 + 粒子，未给整只僵尸逐像素染色。
- **成就/花园的独立美术**：全部走 `theme` 自绘与骨架首帧，未新增 UI 图。

## 4. 明确不做

- **屋顶配方关的花盆约束**。屋顶冒险已启用花盆规则。现有 56 张屋顶关里，35 张卡池不带花盆，143 处预置直接落裸格，这些配方关沿用各自的地形与卡池安排。
- **水路植物不能垫睡莲**：本作数据与既有用例都允许。
- **合理密植**：已落地（每格 3 株），无需再排。
- **刮刮乐 / 光照 / 塔防**：没有对应系统与数据，不伪造玩法。

## 5. 新会话开工清单

```sh
make setup-dev          # 幂等初始化（Linux glibc < 2.38 加 ARGS="--skip-engine"）
make test               # 纯 Lua 门禁（含 planting/zombies/interaction/meta/match_scene）
make audit-mechanics    # 一次性/弹道/tag 分类覆盖率与 world 分派
make verify-levels      # 297 关构建 + 1800 tick
make verify             # 交付前全量（含 audits / test-match）
```

阅读顺序：`src/battle/units.lua` → `src/battle/world.lua` → `src/modes/build.lua` →
对应 `tests/*.lua`。一次只动一条机制，先写能在旧代码上复现的用例，再改实现。

已知噪音：`tests/save.lua` 的存档固定在 `/tmp/pvz-save-test.json`，两份 `make test`
重叠跑会互删存档导致「回读 cleared」失败；串行重跑即可，不要改断言。
