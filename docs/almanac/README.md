# 融合版图鉴数据与实现说明

图鉴要让玩家查到一个单位怎么获得、在场上做什么、能和哪些材料组成新植物，以及去哪一关可以试用。首批图鉴以项目现有的植物挑战和「我是僵尸」关卡为覆盖范围，使用仓库的 4.1 客户端快照核对身份和基准数值。

## 数据文件

| 文件 | 覆盖范围 | 用途 |
| --- | --- | --- |
| [单位索引](units.jsonl) | 482 个植物、121 个僵尸，共 603 条 | 项目 ID、中文名、英文名、客户端类型和数值、Wiki 分类与别名、美术键、挑战关卡角色 |
| [配方索引](recipes.jsonl) | 1,235 条融合和衍生关系 | 按材料查产物，按产物查材料，保留顺序、歧义标记、项目 ID 对照和来源页 |
| [在线 Wiki 目录差异](wiki-index-diff.tsv) | 25 条差异 | 逐项核查新版条目、改名和 Wiki 编号复用 |
| [图鉴跳转关卡](stage-links.tsv) | 245 个目标关卡 | 按关卡和用途统计当前「游玩此关」引用，精选名单见 [精选挑战](../featured-challenges.md) |
| [客户端逐单位索引](../fusion-4.1-unit-reference.md) | 603 个项目 ID | 人工查数值、枚举和取证说明 |
| [逐关排查表](../fusion-4.1-level-audit.md) | 297 关 | 按关卡定位客户端 TextAsset、卡池和机制差异 |

JSONL 每行一个 UTF-8 JSON 对象。同种单位以项目 ID 排序，配方保持来源数组顺序。比如在仓库根目录可以用以下命令查寒冰射手及其所有已索引的配方。

```sh
jq -c 'select(.id == "SnowPeaShooter")' docs/almanac/units.jsonl
jq -c 'select(.result.projectIds | arrays | index("SnowPeaShooter"))' docs/almanac/recipes.jsonl
```

## 来源与版本

| 来源 | 本次核对和取值 |
| --- | --- |
| 融合版 BWIKI | 导航页列出植物、僵尸、融合、进化、武器防具和机制索引。在线植物表有 807 行、僵尸表有 256 行。2026-12-13 读取时索引修订号分别为 106430、83104，已包括 4.2 和 4.3 条目。 [图鉴导航](https://wiki.biligame.com/pvzrh/图鉴) · [植物索引修订](https://wiki.biligame.com/pvzrh/index.php?title=植物图鉴&oldid=106430) · [僵尸索引修订](https://wiki.biligame.com/pvzrh/index.php?title=僵尸图鉴&oldid=83104) |
| GitHub Android 图鉴 | 核对提交 `b8ecdfebadcb07aa9a19bfec78df09e48387fd6e`。列表从 BWIKI 的 `#CardSelectTr` 取名称、缩略图和详情链接，分类读取 Wiki 首页，详情由 WebView 打开。它可作为列表、搜索和分类交互的参考。单位数据追溯到 BWIKI。 [项目](https://github.com/paditianxiu/pvzrh_atlas/tree/b8ecdfebadcb07aa9a19bfec78df09e48387fd6e) · [列表](https://github.com/paditianxiu/pvzrh_atlas/blob/b8ecdfebadcb07aa9a19bfec78df09e48387fd6e/app/src/main/java/com/padi/newcompose/ui/screens/list/ListViewModel.kt) · [分类](https://github.com/paditianxiu/pvzrh_atlas/blob/b8ecdfebadcb07aa9a19bfec78df09e48387fd6e/app/src/main/java/com/padi/newcompose/ui/sort/SortViewModel.kt) · [详情](https://github.com/paditianxiu/pvzrh_atlas/blob/b8ecdfebadcb07aa9a19bfec78df09e48387fd6e/app/src/main/java/com/padi/newcompose/ui/screens/detail/DetailScreen.kt) |
| 仓库 Wiki 快照 | 有 792 个植物、254 个僵尸。实体对象的 `codex`、`mechanics`、`unlock` 等字段可按 Wiki 快照 ID 回查。快照目录名为 `4.1`，条目版本涵盖 4.2。在线目录差异按 Wiki 编号比对标题和首次实装版本。 [植物快照](../../data/pvzrh/4.1/plants.json) · [僵尸快照](../../data/pvzrh/4.1/zombies.json) |
| 4.1 APK 快照 | 植物 764 行、僵尸 240 行客户端数值。关卡直接引用按 `usePlant`、`prePlant`、`izPlants`、`zombiesToAppear`、`izZombies` 投影。数值、枚举、关卡规则冲突时，回查同一版本的客户端配置和跑局记录。 [植物数值](../../data/client/plant-stats.json) · [僵尸数值](../../data/client/zombie-stats.json) · [关卡](../../data/client/stages.json) · [4.1 公告](https://wiki.biligame.com/pvzrh/4.1版本) |
| 本项目 Lua | 游戏界面显示 `Rules.plants` / `Rules.zombies` 的生效值，其上再计算当前模式的价格、场景限制和关卡倍率。 [规则](../../src/battle/rules.lua) · [数值投影](../../src/battle/units.lua) · [4.1 数值核对](../fusion-4.1-numbers.md) |

在线比对结果为植物 17 条新增、2 条改名或版本变化、1 条仅快照有该编号，僵尸 2 条新增、3 条改名或版本变化。植物快照还有 1 条缺 Wiki 编号，未进入按编号比较。比如「浮空三线射手」由旧索引 `1516` 移到 `1517`，在线 `1516` 对应「杨桃三线射手」。僵尸 `010` 现称「黑衣舞王僵尸」，4.3 的「舞王僵尸」使用 `402`。导入时用项目 ID 作为稳定主键，Wiki 名称、Wiki 编号、APK 统计值和关卡类型码各自保留。 [在线差异索引](wiki-index-diff.tsv)

## 单位字段

| 字段 | 含义与展示方式 |
| --- | --- |
| `kind`、`id` | 分类与项目 ID，例如 `plant/PeaShooter`。详情路由、存档和反查都使用这两个值。 |
| `name`、`nameEn`、`wiki.aliases` | 本地化名称和检索别名。查名字和别名时允许多个结果。缺英名时保留客户端名或项目 ID。 |
| `apk.type`、`statValue`、`stageCode`、`pathId` | 依次为 APK 类型名、客户端统计行枚举值、关卡类型码、Unity 资产定位符。向日葵的 `statValue=2`，`stageCode=1`。 |
| `apk` 植物数值 | `cost` 为阳光，`cd`、`attackInterval`、`produceInterval` 为秒，`maxHealth` 为生命，`attackDamage` 为基础参数。占位层为 `layer`，客户端类别为 `categories`。攻击方式决定数值按弹、按次或按范围生效。 |
| `apk` 僵尸数值 | 分开保存 `maxHealth`、`firstArmorHealth`、`secondArmorHealth`、`armor`。展示 IZ 卡价时查 `cost`，出怪侧查 `summonLevel`、`summonWeight`。入水派生形态见 `waterForm`。 |
| `speed` | 僵尸速度快照，单位为格/秒，`source` 与 `chain` 记录 Wiki、继承或未知。加速、弃具和下水等阶段的数值需逐类核对。显示本项目速度时读规则表，保留单位。 |
| `wiki.rarity`、`fusionTier`、`kinds`、`tags` | 分别表示品质、融合层级、一个或多个来源/类别、能力标签。如「稀有品质」「二级植物」「融合植物」「输出」。僵尸同理可同时是防具僵尸和武器僵尸。 |
| `wiki.planting`、`environment`、`bodySize` | 种植或活动环境以及体型，分别用于地形和尺寸过滤。有多项的种植环境保留数组，显示时去掉多余空白。 |
| `wiki.damageType`、`targetRange`、`damageArea`、`attackType`、`specialDamage`、`resist` | 区分怎么攻击、会寻找哪个目标、命中覆盖哪里，以及弱点或免疫。逐单位规则文本见 Wiki 来源页和本地快照。可以把条件写为自己的简短说明，并保留实测状态。 |
| `art.rig`、`art.portrait`、`art.missing` | 仓库资源键。图鉴使用已有卡面与骨架回退。603 条中缺两类素材的 9 条均为 `Tower_*` 植物，可先显示名称。 |
| `stages` | 按原关卡字段保留角色及实际关卡 ID 数组，反查 `Catalog.stage(id)`。同关重复卡牌只记录一次引用。出怪候选和预置角色应显式标记。 |
| `generatedDifferences` | 此次以 `tools/gen_data.py` 投影结果与按 APK 类型回查的统计行比对，共 18 条单位有字段差异。键为生成器字段，值为当前投影，包括 `null` 和少量 Wiki 文本回退。规则层的额外调整另由 `Rules` 提供。 |

数值 0、缺失和负数都保留原含义。攻击间隔为 0 可能代表一次性动作或别处计时，避免计算无穷 DPS。僵尸盲盒的 `cost=-100` 表示使用收益，展示时写「获得 100 阳光」。例如忧郁菇的 APK 冷却为 30 秒，项目规则表为 50 秒，游戏内图鉴显示项目值。向日葵生产间隔在 APK 表为 25 秒，本项目 `Rules` 针对向日葵设为 24 秒。例外见 [Lua 规则](../../src/battle/rules.lua)。

## 配方、衍生与升级

仓库配方快照的 `count` 写为 1,233，`recipes` 数组实际有 **1,235 条唯一 ID**，以数组为准。其中 1,094 条植物融合、128 条植物衍生、10 条物品融合、2 条僵尸融合、1 条物品衍生。5 条标为 `fuzzy`。快照的 `unresolved` 此次均为空，有 4 次物品引用指向物品表里找不到的 `stub:*`。 [仓库配方快照](../../data/pvzrh/4.1/fusions.json) · [Wiki 融合配方](https://wiki.biligame.com/pvzrh/融合配方) · [Wiki 融合图鉴](https://wiki.biligame.com/pvzrh/融合图鉴)

- `materials` 顺序和重复项原样保留。 `ordered=true` 时显示方向，缺少可靠的在场/手持定义时只说明配方有顺序。无序两项可以规范化用于搜索，原记录仍保留。
- 材料和产物各自带 `kind`、`wikiId`、`name`。这里的 `wikiId` 是配方引用的快照键，例如 `FumeShroom`，单位行中的 `wiki.wikiId` 才是 Wiki 的卡号，例如 `1070`。植物/僵尸附带 `projectIds` 和 `inWikiTable`，道具用 `inItemTable`。空项目数组表示未进入 603 个关卡直接引用 ID。
- 可以唯一对应本项目单位、非模糊且纯植物的融合关系有 510 条，其中 43 条只有一个输入。单材料记录有升级、变形等可能性，查用途后再写成可操作配方。仅有名称映射也不能推出任意关卡可用。先发布来源明确的候选，再按模式、手持卡、底座层、位置、工具、解锁和测试确认。
- 客户端 `PlantEvolutionData.txt` 独立记录 14 个基础植物、27 条进化路线、100 个阶段。路线内的场景费用、攻击和血量有自己的上下文。游戏当前 `gen/data/evolve.lua` 结合路线相邻节点和经典叠种对。叠种能否命中还要看实际卡池、格子和模式。 [进化数据](../../data/client/plant-evolution.json) · [Wiki 进化路线](https://wiki.biligame.com/pvzrh/诸神进化路线)
- 物品、防具、词条应由各自的键连接。武器防具目前有 83 个快照，提供韧性、磁性、持有者和掉落线索。射击模式的专属图鉴有 79 条词条记录及 113 个植物引用。可以为这些数据留扩展入口。 [武器防具快照](../../data/pvzrh/4.1/weapons.json) · [Wiki 武器防具](https://wiki.biligame.com/pvzrh/机制/武器与防具) · [射击图鉴](../../data/client/shooting-almanac.json)

### 可用于核对的例子

| 实体或关系 | 图鉴应怎么表达 | 游戏和关卡证据 |
| --- | --- | --- |
| 豌豆射手 `PeaShooter`、向日葵 `SunFlower` | 冒险初始可选。展示阳光与冷却，产出植物有单次收益及产出间隔。 | 冒险第 1 关需要带向日葵，第一次种下它才触发相应的开波教学。 [冒险规划](../../src/modes/adventure.lua) |
| 寒冰菇 + 豌豆射手 → 寒冰射手 | Wiki 配方 `recipe:SnowPeaShooter:400` 为无序参考，冰豆减速和冻结独立描述。 | 挑战 `1034` 的传送带直接有寒冰射手。冒险第 15 关预置寒冰射手讲冻结。 [寒冰射手](https://wiki.biligame.com/pvzrh/寒冰射手) · [寒冷测试](../../tests/mechanics_cold.lua) |
| 大喷菇 + 肥料 → 忧郁菇 | 明确肥料是道具。另有本项目的大喷菇叠加忧郁菇卡升级路径，单独列出操作条件。 | 冒险第 17 关通关解锁忧郁菇，第 18 关有升级教学。 [忧郁菇](https://wiki.biligame.com/pvzrh/忧郁菇) · [战斗结算](../../src/battle/world.lua) |
| 缠绕水草与坚果家族 | 水草坚果使用 `KelpNut`，缠绕水雷与缠绕地雷用不同 ID，两个有序配方保留材料方向。 | 挑战 `1313` 的卡池和预置都有水草坚果。 [缠绕水草](https://wiki.biligame.com/pvzrh/缠绕水草) · [水草坚果](https://wiki.biligame.com/pvzrh/水草坚果) |
| 普僵 `NormalZombie`、铁桶僵尸 `BucketZombie` | 普僵基础生命 270，铁桶僵尸本体 270 加第一层防具 1100。入水派生形态可以互相跳转。 | IZ 关 `101` 提供普僵，`104` 提供铁桶僵尸。挑战 `1018` 的两者均来自出怪候选。 [普僵](https://wiki.biligame.com/pvzrh/普僵) · [铁桶僵尸](https://wiki.biligame.com/pvzrh/铁桶僵尸) |
| 撑杆僵尸 `PolevaulterZombie` | 介绍一次翻越、体型如何拦截、失杆后行为。基础速度与失杆速度各自标注。 | `1034` 的出怪候选之一，可以和高耸植物一起作为机制样本。 [撑杆僵尸](https://wiki.biligame.com/pvzrh/撑杆僵尸) · [玩法核对](../fusion-4.1-rules.md#6-战斗判定与优先样本) |

## 游戏端数据和交互

`make data` 生成一份 `gen/data/almanac.lua`。`plants[id]` 和 `zombies[id]` 记录别名、分类、环境、能力字段与配方引用。`recipes` 保存能挂到项目条目的双材料或更多材料的融合资料，当前有 882 条。生成器沿用单位配表的 Wiki 匹配结果，并跳过带歧义、材料无解或属于衍生关系的记录。详表仍保留这些记录供排查。游戏从 `src/data/catalog.lua` 读取编译后的数据，关卡、数值和美术继续使用既有配表。 [数据构建](../../tools/gen_data.py) · [图鉴场景](../../src/scenes/almanac.lua)

| 界面 | 第一版设计 |
| --- | --- |
| 浏览 | 保留植物、僵尸两个页签。植物优先按冒险解锁顺序显示，僵尸优先展示原型。卡片显示本地化名称、可用肖像，以及阳光或总韧性。筛选菜单可以直接选融合层级、单位类型、环境或常用能力。 |
| 单位详情 | 显示游戏数值和参考资料。植物附冒险解锁关，僵尸分开列本体与两层防具。资料缺失时回退到已有规则条目，返回列表保留筛选和页码。 |
| 配方 | 按「如何获得」和「能做成什么」双向查。有现有规则入口的叠种升级标为「本作叠种升级」，其余展示为「融合版资料」。有顺序的配方显示材料方向，包含道具时显示道具名。 |
| 在哪试用 | 植物优先推荐可直接拿到卡片的挑战，预置、IZ 对手阵容用对应角色标记。僵尸优先推荐实际能发卡的 IZ 关，其次是植物挑战的出怪候选。「游玩此关」从完整目录开战并记下最近游玩，试用结束可回到原条目。 |
| 待扩展 | 给名称和别名加搜索，允许点配方材料打开对应详情。后续如带入首次遇见和已尝试融合的进度，分别记录获取、遇见和使用。 |

完整编译阶段保留现有的项目 ID 和美术映射。新增资料值进入字库扫描，固定界面文案走双语词典。退出详情时保留列表的页签、筛选和位置。后续验收至少覆盖冷却覆盖、负卡价、双层护甲、形态链接、同名条目、参考配方顺序、缺美术回退，以及挑战入口与关卡 ID 的对应。
