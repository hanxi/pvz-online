# 融合版 4.1 玩法规则与逐关验收

本文以仓库内 297 个关卡为范围。关卡列表、实体和开局配置取自融合版 4.1 Android 包。精确常量、公式和模拟器记录集中在[数值与生效条件](fusion-4.1-numbers.md)，原始标量见[逐关数值表](fusion-4.1-stage-values.md)。按关核对可从[逐关排查表](fusion-4.1-level-audit.md)和[植物与僵尸索引](fusion-4.1-unit-reference.md)进入。[机制落地清单](mechanics-status.md)记录本项目现有功能，[关卡台账](parity-levels.md)里的出怪数是 Lua 模拟值。

## 1. 证据和版本

| 标记 | 证据 | 可以确认的内容 |
| --- | --- | --- |
| APK 配置 | APK 的 Unity TextAsset、序列化数值表 | 某关实际提供的输入、预设单位、具体字段是否存在、基础数值 |
| APK 逻辑 | ARM64 `libil2cpp.so` 与 `global-metadata.dat` | 已追到字段、分支和回调的运行规则。单独定位到方法名的条目标为待测 |
| MuMu 对局 | 同一份 4.1 APK 的画面、游戏内图鉴及录像 | 样本的难度、操作、资源变化和可见事件。录像时间按单局条件解释 |
| 运行时跟踪 | MuMu 的 ARM64 IL2CPP 入口参数、对象字段和返回值 | 原版加载到的关卡配置与采样局真实进入的代码路径。 [覆盖与事件记录](fusion-4.1-runtime.md) |
| Wiki | 仓库的 4.1 图鉴快照，以及公开机制、地图和单体页面 | 能解释哪些交互需要复测。在线页面会更新，遇到冲突优先用同一 APK 的逻辑或实机录像 |
| 项目 | `src/`、`tools/gen_data.py`、现有用例 | 当前 Lua 行为及其假设，用于定位差异 |

APK 的 `AndroidManifest.xml` 报告 `versionName=4.1`，包名为 `com.LanPiaoPiao.PlantsVsZombiesRH`，SHA-256 为 `6272551fd2573bd3e342acf1a214aa0ee6d44833260babe600e27301ef9a6390`。通过 UnityPy 1.10.18 枚举 `assets/bin/Data/data.unity3d`，从 313 个 TextAsset 找到并解析 297 个关卡资源（`level*` / `*CustomIZ*`）。客户端 4.1 的旅行进化重做，4.2 才加入平行时空冒险。当前项目的 205 个植物关主要是配方/植物挑战样本，92 个为自定义 IZ。完整游戏目录另外含主线各世界、旅行、塔防、生存、砸罐等玩法。 [4.1 更新公告](https://wiki.biligame.com/pvzrh/4.1版本) · [Wiki 关卡目录](https://wiki.biligame.com/pvzrh/关卡)

Windows 上的 MuMu 已运行同一份 4.1 APK 并取得对局样本。Lua 逐关修正时用 APK 配置核对输入、用对应的代码分支和对局样本核对生效规则。未采集的事件轨迹和未解出的分支仍标为待测。快照目录名是 `4.1`，其中也可能混有图鉴的后续更新、拼写别名、衍生单位和占位条目。 [模拟器记录和静态证据](fusion-4.1-numbers.md#取证结果)

## 2. 关卡输入与开局顺序

独立解包后，以 TextAsset 名对齐关卡快照。5 个 IZ 章首资源的全角冒号及 1 个配方资源的引号在快照名里改为下划线。297 个资源逐个核对了场景、波数、初始阳光、计时/倍率、卡池、预置和 IZ 数字类型及坐标等字段。两条提示文本有标点或表情差异。`308` 的原始 JSON 重复写了卡池，原版读取第一处，当前快照保留最后一处。原始预置中的 IZ 承托、属性和朝向另见 §7。关卡 ID 由文件名映射生成，数字类型码、Wiki 编号、Lua ID 各有自己的命名空间。 [关卡快照](../data/client/stages.json) · [关卡 ID 映射](../data/pvzrh/4.1/client-levels.json) · [308 实测](fusion-4.1-runtime.md#iz-308-的卡池差异)

| 输入 | 读取方式与验收 |
| --- | --- |
| `sceneType`、`levelType`、`levelNumber` | 先选择场景及玩法，再套用关卡配置。验证场景几何、日夜、迷雾、工具和胜利条件。`level1` 的类型 11 对应 APK 的 `CustomLevel`，`usePlant` 为空。Lua 将它当作教程并添加了五张回退卡。 |
| `theSun` | Explore 分支直接写解析值，含显式 0 和缺省的解析默认 0。传送带消耗规则和初始阳光分别取证，42 个带关中有 11 个显式非零样本。 |
| `usePlant` | 对照卡槽可用植物、出现顺序、重复卡（例如 `1278`）和选卡入口。先保留原表顺序及重复项用于溯源，去重、截断或分类应来自模式逻辑。 |
| `prePlant` | 这批配方资源每项提供类型与 0 基行列。初始化要先处理地图、格子和预置，然后进入玩家可操作阶段。注意裸地、水面、同格多对象与超出项目网格的样本。 |
| `zombiesToAppear` | 是候选类型池。关联僵尸等级、权重、地形、关卡阶段和难度。297 个原始 JSON 没有逐波配置字段，APK 的其他关卡接口可以承载固定刷怪和事件。 |
| `maxWave`、`firstWaveCountdown`、`nextWaveInterval` | 最大波数、首波时钟和间隔输入。缺省、0、正数三种分别核查。同一对时间输入下，高火力和低火力的实际间隔可能不同。 |
| `zombieHealthMultiplier`、`zombieSpeedAdder` | 原值分别写入配置生命和速度倍率。普通敌人生命字段大于 0 时直接作倍率，速度初值乘速度字段，恰为 0 时使用 1。Lua 已按倍率应用，生命按本体与两类防具分别截断。 |
| `convay`、`convayTimer`、`gloveCD` | 以 APK 原始拼写检索。逐项观察带首卡、后续选卡和卡满、使用与清除、初始阳光、手套冷却。 `BoardConfig` 还有独立的传送带和手套速度字段。 |
| IZ 的 `plants`、`zombietTypes`、`dropSunPerPlant`、`redlineColumn`、`recommendDifficulty` | 读取原始对象的属性和红线，按 §7 处理。项目快照把前两个字段分别整理为 `izPlants`、`izZombies`。 |
| `tips`、`references` | 提示用来定位关卡设计要展示的交互、应试路线和陷阱。引用字段应保留，进入战斗后还要确认提示与实际操作对应。 |

客户端自带 `LevelCreatorHelp` 和 `LevelData.get_OrderedSpawns` 还描述了固定波次与指定行、禁用自然出怪/阳光/小推车、事件图、卡价冷却覆盖等编辑能力。当前范围里这批 TextAsset 没有这些新格式字段。将来发现某关有额外行为时先查其模式实现、预定义类和事件资源。

## 3. 波次、难度与出怪

### 波次时钟〔APK 逻辑〕

- `Board.LevelUpdate` 周期性更新僵尸血量统计，随后在允许自然出怪的状态进入 `Board.NewZombieUpdate`。当血量满足阈值且累计 `holdOnTime > 4.2` 时，普通路径把剩余倒计时收短到至多 1.8 秒，并清零 `holdOnTime`。该累计值可跨普通波保留。常规阈值是出生时计量血量的 40%–65%，第 9、19、29…波阈值为 0。随机玩法有独立分支。 [血量与计时](fusion-4.1-numbers.md#倒计时与血量门槛) · [运行时记录](fusion-4.1-runtime.md#配方关-1034-寒冰射手)
- `Board.NewZombieUpdate` 识别第 10、20 等旗帜波，触发 `HugeWaveEvent`，然后根据 `holdTimer3` 或请求状态进入发怪。普通路径先检查整十波警报，递增波号后再检查是否末波。`1116` 的第 39 波跳过整十波警报等待。 [末波指令核对](fusion-4.1-runtime.md#配方关-1116-冰瓜的末波分支)
- 原始 `BoardConfig..ctor` 可读出 `firstWaveArrivedTimer=15`、`waveInterval=30`、`holdTimer=4.2`、`holdTimer2=1.8`、`holdTimer3=5` 秒，以及 `conveyInterval=6`。这些是构造起点。场景、模式和关卡可覆盖，需继续追 `Board.SetUniqueLevel`、配置读取和开场阶段，再解释具体关的缺省与 0。
- Lua `plan_waves` 从关卡明细读取首波、波间和僵尸候选，Explore 缺省为 15 秒、30 秒。关卡名单按普通难度 2 的点数预算和种子生成，战斗按当前波剩余血量决定能否缩短倒计时。整十波先发出警报，再等 5 秒刷怪，其他末波直接进入清场流程。 [Lua 回归记录](fusion-4.1-numbers.md#lua-波次回归)

### 敌人预算与地形〔APK 逻辑和 Wiki〕

| 顺序 | 客户端中可定位的行为 | 后续逐关记录 |
| --- | --- | --- |
| 候选池 | `InitZombieList.InitZombie` 有普通、冒险、挑战、生存等路径，`SetAllowZombieTypeSpawn`、`AllowZombies` 等参与过滤。 | 开局预览、头两波、首旗前后、尾波分别记出现的种类。 |
| 等级与权重 | 普通初始预算为 `max(1, trunc(M × 波数 / 3))`，`summonLevel` 是出怪计点，`summonWeight` 是抽样权重。可配置每类型的闭合波次区间，还有特殊追加与召唤路径。 | 比较种类首次出现的波次、同波人数、不同局的频率。若关卡有额外生成，查具体触发入口。 [预算和选怪](fusion-4.1-numbers.md#预算和选怪) |
| 选行 | `BoardSpawner` 有水、河、陆地和特殊僵尸路径，还有按行出怪数及小推车保护筛选的入口。 | 记录选择时的候选行、真正出现的行、下水形态、跳线/飞行/绕河路线。不能以 Lua 当前的均匀选行作为基准。 |
| 难度 | Wiki 记普通难度的出怪量级依次为 1、3、5、7、10、10 倍，高档还改变速度、减伤、防具交互和尾波追加。皮肤挑战另改血量与计时。 | 先锁定关卡所在模式和同一难度，再比波次。难度倍率的基数、取整和特殊模式覆盖仍需 APK/实机确认。92 个 IZ 资源的推荐难度全为 0。 |

[难度与出怪](https://wiki.biligame.com/pvzrh/机制/难度与出怪) · [4.1 更新公告](https://wiki.biligame.com/pvzrh/4.1版本)

## 4. 场景、资源与卡牌

下表覆盖本批 19 个 `sceneType`。地图效果来自 Wiki，几何歧义仍按相同 APK 的最终运行值复测。[项目网格表](../tools/manifest/scenes.json)把格数、水路、夜色等作为当前 Lua 的输入。[scene-settings.json](../data/client/scene-settings.json)记录了汇编跳转表的部分写入值，其中 `_raw` 中的浮点数可能显示为整数位模式，例如 `1077936128` 对应 float 3.0。它也只反映部分分支的写入，不能直接视为整张图的最终数值。

| 场景 | 4.1 逐关应核的玩法 |
| --- | --- |
| `Day` / `Day_6` | 白天陆地，分别 5、6 行。自然天降。验证日照对卡牌/蘑菇的实际影响，草坪、需要厚土和可裸地的类别分开试。 |
| `Night` / `Night_6` | 夜间陆地，图鉴分别为 5、6 行。自然天降受夜间标记抑制。APK 的 `Night` 场景分支写入 150 初始阳光，后续针对关卡的覆盖仍需追。Lua 的回退值是 300。普通黑夜有墓碑初始化和大波供墓碑等路径，查 `Board.Start → SetGrave`、`Board.SupplyGrave`。 |
| `Pool` / `NightPool` | 中间两行水。后者有右侧迷雾及夜间阳光限制。本项目 `NightPool` 的 `fog=false`。需测迷雾是否只挡显示，路灯、三叶草如何移除/抑制。 |
| `ReversalPool` | 上下各两条水路，中间陆路。用这张图验水、陆分别选行及换行限制。 |
| `BigPool` | 本 APK 的场景分支写入 6 行，并把前 5 行设为水路，和 Lua 的现有水路矩阵吻合。当前 Wiki 的图为 5×10、上 4 行水。修 4.1 的 IZ 关时，脑子数量仍需按模式最终初始化计数。 |
| `Roof` | 图鉴为裸地屋顶，靠花盆或特许植物。左段坡面影响平射实体弹。比较预置是否按特殊入口获得承托、玩家后种如何校验、哪些伤害受斜坡影响。 |
| `Travel_roof` / `Travel_roof_dusk` / `Travel_roof_night` | 图鉴为 6×10 裸地平顶，项目三种配置都有坡度。日间/黄昏/夜间对天降和植物机制的影响分别确认。 |
| `RoofPool_night` | 夜间平顶泳池。中两行为水，其余裸地，测试睡莲和花盆分别承托及每种僵尸的合法路线。 |
| `IZDay` | 典型 5 行 IZ，右侧落兵、左侧脑子、无自然天降。IZ 同样会借用泳池、屋顶等场景，交互以模式加场景共同判定。 |
| `NormalBeach` / `TreasureBeach` | 普通沙滩与宝藏沙滩。宝藏图需测随机宝藏格、探宝植物加速、奖励类型及触发时机。 |
| `LavaBeach` | 熔岩格独立于普通格，需测对植物与僵尸的周期伤害、花盆优先及免疫。 `LavaPool` 为另一个地图，地形与规则应按实际 scene ID 核对。 |
| `River` | APK 在第 2–4 行、第 4–7 列布置水区（1 基），另写入河道的上下边缘格。Lua 的种植和布阵水格已按画面校准，上下边缘为第 1、5 行的第 5、6 列。查 `HandleRiverTerrain` 核对僵尸绕行、换行入水及泳圈形态。 |
| `MidMap` | APK 场景分支与 Wiki 都是 8×17，项目为 7×10。实测先确认可种区域、刷怪边界和摄像机，之后才修整场节奏。 |

[地图特性](https://wiki.biligame.com/pvzrh/机制/地图特性)

Lua 已按现有背景的草纹校准 `Day`、`Day_6` 和 `Night` 的渲染锚点与格距。当前 `Night_6` 仍沿用五行夜晚贴图。普通屋顶的左半边瓦片随坡度上升，点击区域和实体坐标目前仍按水平行计算。

### 战前选卡与植物解锁

- **冒险选卡〔MuMu 对局〕**。4.1 冒险第 1 关用初始档实测有战前选卡和僵尸预览。豌豆射手、向日葵可选，带入后同类候选分别显示副卡价 200、100。 [冒险第 1 关样本](fusion-4.1-numbers.md#冒险-1-1-对局样本)
- **存档进度〔APK 元数据、Wiki〕**。4.1 元数据包含 `advLevelCompleted`、`IsPlantUnlocked`、`SetPlantUnlock`、`plantTypes_unlocked` 与 `PlantUnlockedIfPassedThisLevel`。Wiki 把冒险第 1 关奖励记为樱桃炸弹，第 2 关记为坚果，并记录了有独立解锁条件的特殊植物。其他关卡的奖励和解锁作用范围需继续按 4.1 分支核查。 [冒险第 1 关](https://wiki.biligame.com/pvzrh/冒险模式_第1关) · [冒险第 2 关](https://wiki.biligame.com/pvzrh/冒险模式_第2关) · [基本玩法](https://wiki.biligame.com/pvzrh/基本玩法)
- **模式固定供卡〔MuMu 对局〕**。配方关 `1034` 直接进入传送带，由关卡 `usePlant` 提供抽卡池。原版 IZ `101` 提供从本关卡池选择僵尸的界面，Lua 的 IZ 入口仍直接使用该关卡池。 [配方关样本](fusion-4.1-numbers.md#配方-1034-寒冰射手对局样本) · [IZ 样本](fusion-4.1-numbers.md#iz-101-光茵荏苒对局样本)
- **主副卡冷却〔APK 指令〕**。普通种植只重置手上那张 `CardUI` 的 `CD`，每张卡分别更新自己的计时。Lua 已按实际卡槽扣费和结算冷却。 [主副卡冷却指令](fusion-4.1-runtime.md#冒险选卡冷却)
- **Lua 冒险入口**。主菜单的「冒险模式」使用项目的白天草坪和自编波次。第一关需带向日葵，种下后开始完整的首波倒计时，等待种植时天降阳光照常推进。原版实测的后续融合、补卡教学见冒险样本。`100093` 的 APK 资源是 `level1`，`LevelType=11` 对应 `CustomLevel`，场景为 `Night`。 [Lua 冒险回归](../tests/scenes.lua) · [APK 资源比对](fusion-4.1-runtime.md#覆盖情况)

Lua 第 3–5 关延续 Wiki 记载的奖励顺序和出场僵尸类型。以下时间、预置与 10 张选卡上限属于项目配置。通关进度单独保存，旧档仍可从已通关关数接续。

| 关卡 | Lua 开局与波次 | 通关解锁 |
| --- | --- | --- |
| 3 | 初始阳光 500，首次出怪在 16 秒，引入铁桶僵尸，两次旗波 | 手套。第一次通关后显示入口 |
| 4 | 预置一株坚果供移动练习，首次成功移动后倒计时 12 秒，引入撑杆僵尸，两次旗波 | 土豆雷主卡与副卡 |
| 5 | 初始阳光 500，首次出怪在 17 秒，可带土豆雷，引入豌豆射手僵尸，两次旗波 | 大嘴花主卡与副卡 |

第 4 关等待移动期间天降阳光照常推进，手套在成功移动后冷却 10 秒。手套课程使用项目的坚果预置。Wiki 的第 3 关坚果融合与第 4 关移动融合脚本尚待对照 4.1 实机。 [第 3 关](https://wiki.biligame.com/pvzrh/冒险模式_第3关) · [第 4 关](https://wiki.biligame.com/pvzrh/冒险模式_第4关) · [第 5 关](https://wiki.biligame.com/pvzrh/冒险模式_第5关)

第 6–8 关沿用白天草坪，每关初始阳光 500，旗波数量与解锁顺序参考 Wiki。下表时间为 Lua 编排。

| 关卡 | Lua 开局与波次 | 通关解锁 |
| --- | --- | --- |
| 6 | 首波 19 秒，两次旗波。钻石套娃脱甲后依次变为黄金、白银和路障僵尸。 | 惊喜礼盒 |
| 7 | 需携带礼盒。成功开盒后首波倒计时 15 秒，三次旗波，引入樱桃读报僵尸。 | 记录通关并进入第 8 关 |
| 8 | 首波 18 秒，三次旗波，引入铁门、铁桶豌豆和铁桶坚果僵尸。 | 高坚果，可种在坚果底座上 |

冒险礼盒用本局种子从豌豆射手、向日葵、坚果、土豆雷、樱桃炸弹、大嘴花中抽取一株，扣礼盒卡槽的费用并进入冷却。种在已有植物上会拒绝并保留阳光。第 7 关的叠种融合、后续读报教学与第 8 关的铁桶拾取教程仍需对照 4.1 实机。 [第 6 关](https://wiki.biligame.com/pvzrh/冒险模式_第6关) · [第 7 关](https://wiki.biligame.com/pvzrh/冒险模式_第7关) · [第 8 关](https://wiki.biligame.com/pvzrh/冒险模式_第8关)

第 9 关用预置坚果提供一次高坚果升级练习。关卡起始阳光 500，三次旗波，通关同时解锁火红莲和小喷菇。火红莲吸弹和肥料产出仍需核对 4.1。 [第 9 关](https://wiki.biligame.com/pvzrh/冒险模式_第9关) · [火红莲](https://wiki.biligame.com/pvzrh/火红莲)

第 10 关使用五行夜晚草坪，初始阳光 150，夜间没有天降阳光。种下一株小喷菇后首波倒计时 13 秒，场上三座墓碑随棋盘绘制并阻挡种植。末旗从每座尚存墓碑各刷一只普僵或路障僵尸。墓碑位置与波次为项目编排。通关解锁大喷菇。 [第 10 关](https://wiki.biligame.com/pvzrh/冒险模式_第10关)

第 11 至 13 关均为五行夜战，开局 150 阳光，无自然天降阳光。项目按下表编排波次和墓碑位置。末旗仍从未清除的墓碑额外出怪。

| 关卡 | 旗数 | 主要敌人和应对 | 通关奖励 |
| --- | --- | --- | --- |
| [第 11 关](https://wiki.biligame.com/pvzrh/冒险模式_第11关) | 1 | 普僵、路障僵尸、铁门僵尸。每次喷击同时伤害铁门和本体，门后的本体可先归零。 | 魅惑菇与墓碑吞噬者的主副卡 |
| [第 12 关](https://wiki.biligame.com/pvzrh/冒险模式_第12关) | 1 | 普僵、路障僵尸、读报僵尸、橄榄球僵尸。清醒的魅惑菇被一口吃掉后翻转啃咬者。墓碑吞噬者用 5 秒清除墓碑。 | 肥料工具 |
| [第 13 关](https://wiki.biligame.com/pvzrh/冒险模式_第13关) | 2 | 普僵、路障僵尸、撑杆僵尸、读报僵尸、橄榄球僵尸。初始一袋肥料和一株练习用坚果。 | 胆小菇的主副卡 |

第 13 关的肥料由战斗顶栏收纳，每过 70 秒加一袋。点击肥料后选择目标格，可恢复同格植物韧性、结束大嘴花咀嚼、催熟土豆雷，以及把最上层的坚果或大喷菇升为高坚果或忧郁菇。空格和没有施肥效果的目标保留库存。Lua 目前用顶栏库存代替左上角的可拾取掉落物。火红莲掉落、阳光菇成长和其他紫卡升级还需补齐。 [肥料](https://wiki.biligame.com/pvzrh/基本玩法#肥料) · [墓碑吞噬者](https://wiki.biligame.com/pvzrh/墓碑吞噬者) · [魅惑菇](https://wiki.biligame.com/pvzrh/魅惑菇) · [大喷菇](https://wiki.biligame.com/pvzrh/大喷菇)

第 14、15 关继续使用五行夜间草坪，各有 150 初始阳光和两次旗波。第 14 关加入铁桶，通关解锁寒冰菇。第 15 关引入舞王撑杆，通关解锁毁灭菇。波次和墓碑位置由项目编排，第 14 关首波在 18 秒、两旗在 94 和 184 秒，第 15 关对应 16、96 和 188 秒。 [第 14 关](https://wiki.biligame.com/pvzrh/冒险模式_第14关) · [第 15 关](https://wiki.biligame.com/pvzrh/冒险模式_第15关) · [Lua 关卡配置](../src/modes/adventure.lua)

第 15 关用第二行的两株寒冰射手与首波路障僵尸示范冻结。冰豆每发累计 10 点，达到 100 点后冻结 4 秒并清零，后续阈值升至 200，冻结期间冰豆伤害为四倍。示范植物留场参与本局。通关前入场会显示提示，已通关重玩时可直接开战。 [寒冰射手](https://wiki.biligame.com/pvzrh/寒冰射手) · [冻结状态](https://wiki.biligame.com/pvzrh/机制/状态属性)

舞王撑杆在跨过植物后从落点的上下左右召唤伴舞撑杆，出生格须在场内且为陆地。普通坚果可被越过，高坚果挡住翻越及召唤。普通、舞王及伴舞撑杆翻越后的移速为每秒 0.08 格。魅惑僵尸与敌对僵尸在同一行接战时会相互啃咬，魅惑友军阵亡不计入击杀。 [舞王撑杆僵尸](https://wiki.biligame.com/pvzrh/舞王撑杆僵尸) · [撑杆僵尸](https://wiki.biligame.com/pvzrh/撑杆僵尸)

### 阳光和操作

- **自然天降〔APK 逻辑〕**。 `Board.LevelUpdate` 仅在 `fallSun` 开启，并且未进入夜、禁自然阳光、传送带、种子雨等分支时调用 `SunUpdate`。Lua 已在夜间、传送带与 IZ 跳过普通天降。日志分别记起始值、生成方式、拾取时点和入账值。
- **植物产出〔APK 逻辑和 Wiki〕**。 `Producer` 有产出计时与独立生成入口。 `CoinSun` 处理价值、位置和拾取。普通小、中、大阳光外还有特殊值和模式加成。阳光菇的 Wiki 数值为幼年 15、成年 25，间隔 25 秒，约 120 秒成长。分别观察初次产出、成长、融合后保留与拾取。 [阳光菇](https://wiki.biligame.com/pvzrh/阳光菇)
- **传送带〔APK 逻辑〕**。从 `ConveyManager.GetCardPool`、`GetCardCount`、`GetCardType`、`NewCardUpdate` 和 `ClearCards` 追到有容量、池选择及同种卡计数的路径。Lua 首张约 1 秒，按配置的间隔从保留重复项的关卡卡池抽取。固定出口位置、同种卡上限、出卡权重、清带及特殊模式下的资源覆盖待逐类取证。
- **卡片与工具**。用融合版的基础卡价与冷却作为起点，核对模式折扣、融合耗材的卡槽冷却、同种卡互相影响和模仿者的取值。 `rules.lua` 的 `CLASSIC_RECHARGE` 源于经典档位，是项目覆盖。手套、铲子和修补分别观察费用、冷却、移除哪层、是否保留血量和计时。传送带卡、地形工具、功能卡按不同入口记录。
- **昼夜加价、咖啡豆和光照〔Wiki，APK 有对应入口〕**。图鉴的咖啡豆能让目标植物及副卡恢复常价，例子包括白天蘑菇的场景加价。Lua 目前实现的是白天蘑菇睡眠和咖啡豆唤醒。测试同一株在日夜两图的卡价、出手和产出，再测咖啡豆前后的卡价与状态。路灯花在迷雾、光照值和融合产物上的作用也要分别测。可从 `CoffeeBean.AttributeEvent`、`CoffeeBean.AnimDie`、`CreatePlant.AdjustLightLevel`、`Plantern.GetLight` 继续追。 [咖啡豆](https://wiki.biligame.com/pvzrh/咖啡豆) · [路灯花](https://wiki.biligame.com/pvzrh/路灯花)

## 5. 放置、融合与体型层

| 规则 | 观察方式 |
| --- | --- |
| 同格不同层 | 从 `CreatePlant.CheckBox`、`SetLayer`、`SetPuffLayer` 和格子系统追底座、主体、外壳、地刺与空中单位。记录放置顺序、前后层、攻击优先级、施法/铲除目标。预置直接载入与玩家落卡各测一次。 |
| 裸地、水面及特例 | 草坪、裸地、厚土、水面、空中是不同的落点约束。分别试花盆、睡莲、水生直接落水、浮空、地刺。查带承托/移除承托/融合承托后的合法性和目标是否存活。 |
| 密植与体型 | `IsPuff` / `SetPuffLayer` 用来复核支持密植的单位、同格槽位与超额行为。高耸、浮空、左右跨格影响翻越、碾压和选择目标。当前 Lua 小喷菇族统一每格 3 株和两格炮规则属于待逐族核对的实现。 |
| 融合与叠种 | `MixData` 有 `AddRecipe`、`AddOrderedRecipe`、`TryGetMix`，`CreatePlant.CheckMix`、`GetMixLayerPriority`、`MixEvent` 决定候选与触发。正反材料顺序各验一次，附带底座/南瓜再各验一次，检查耗材、产物、血量、层、方向、融合时技能和可否再次融合。 `gen_evolve` 的升级替换只覆盖部分场景。 |
| 关卡限制和产物 | 把直接卡、预置、普通融合、跨关解锁、变体、召唤、词条或工具获取分开记录。配方挑战经常只给材料卡。先证实原版可走的融合路径，再判断某卡池是否缺牌。用 `fusions.json` 的材料 ID、顺序、`fuzzy`、`unresolved` 定位，最终按客户端路径判定。 |
| 触发事件 | 种植完成、融合完成、落地即触发、被啃到阈值、死亡、被铲、被碾压各有不同时间点和消耗。带传送带、工具、卡组限制的同一植物需要对应的进入路径。 |

[融合配方](https://wiki.biligame.com/pvzrh/融合配方) · [技能与大招](https://wiki.biligame.com/pvzrh/机制/技能与大招) · [底层机制](https://wiki.biligame.com/pvzrh/机制/底层机制)

## 6. 战斗判定与优先样本

卡价、血量或攻击间隔对应的是特定单位的基础数据。技能测试记录**触发条件 → 候选目标 → 判定范围 → 实际结算 → 结束/再次触发条件**。若单位通过融合或召唤取得，加记材料、生成时机、阵营和携带状态。

| 判定族 | 逐关查什么 |
| --- | --- |
| 目标与弹道 | 同行向前、反向、邻行、穿透、范围、随机/追踪、投掷与手动瞄准分别测。检查索敌范围和命中范围、首发与连射间隔。记录屋顶、低姿态、水下、空中和脱离目标后的行为。 |
| 基础伤害与防具 | 分别记本体、一类防具、二类防具、武器。比较平射、投掷、穿透、溅射、灰烬、反伤、代码判定。确认是否跨层、伤害溢出、武器剥离、暴怒阈值及难度修正。 `Zombie.TakeDamage`、`ApplyDamage`、`FirstArmorTakeDamage`、`SecondArmorTakeDamage` 可继续追。 |
| 冷、火、毒及控制 | 冷状态、冻结积累和硬冻结分开。查火与冰、冻住后倍率、防寒、再次冻结阈值，和多段命中叠加。毒、蒜换行、潮湿、魅惑、禁用特技、击退分别看免疫、解除条件及先后顺序。 |
| 收益和状态机 | 磁吸和铁器回收、生产、治疗、修补、亡语、战吼看触发源、目标集合、次数和冷却。接触爆炸、定时地雷、跳砸、吞噬使用不同的动作阶段。 |
| 敌人特技和出生方式 | 路障与铁桶先分伤害层。有防具破裂变形的读报类需逐阶段计量。跳跃/飞行/潜水、矿工、蹦极、车辆碾压/冰道、舞王召唤、植物头射手、巨人和首领分别记录合法目标和行动阶段。 |
| 格子与胜负 | 分开地图生成地块、单位触发弹坑/冰道、事件持续时间和恢复种植条件。普通关验证尾波排队和存活敌人清理后才结束，进家与割草机事件按模式处理。特殊目标和 IZ 用各自胜负入口。 |

图鉴的基础数据和伤害结算例子。 [攻击与伤害](https://wiki.biligame.com/pvzrh/机制/攻击与伤害) · [状态属性](https://wiki.biligame.com/pvzrh/机制/状态属性) · [武器与防具](https://wiki.biligame.com/pvzrh/机制/武器与防具) · [子弹与特效](https://wiki.biligame.com/pvzrh/机制/子弹与特效)

| 样本 | 需要能独立验证的规则 |
| --- | --- |
| `DoomShroom` 毁灭菇 | 1800 灰烬伤害，棋盘距离约 3.7 格。范围内本体韧性不超过 1800 的敌人可穿防具斩杀。清除同格植物，陆地留下 180 秒弹坑，水格无坑。碾压引爆和融合战吼仍待核对。 [毁灭菇](https://wiki.biligame.com/pvzrh/毁灭菇) |
| `IceShroom` 寒冰菇 | 爆发脚本对地面敌人造成 20 点伤害，地面和飞行敌人都冻结 4 秒。冻结期间保留 10 秒寒冷，解除冻结后开始消耗。 [寒冰菇](https://wiki.biligame.com/pvzrh/寒冰菇) |
| `ScaredyShroom` 胆小菇 | 同行及邻行敌人靠近时缩头停火，离开后恢复远射。Lua 用相邻行和横向 1.5 格判定恐惧范围，融合变体的范围与繁殖还需核对。 [胆小菇](https://wiki.biligame.com/pvzrh/胆小菇) |
| `FumeShroom` 大喷菇 | 用同一行多个僵尸及铁门测试穿透与前方有效距离，然后用另一行和边界外靶子做对照。 [大喷菇](https://wiki.biligame.com/pvzrh/大喷菇) |
| `SnowPeaShooter` 寒冰射手 | Wiki 的冰豆每次加 10 冻结值，对已冻结者为 4 倍。比较命中前已冻结、恰好达到阈值、通过树桩变弹和遇防寒的结果。 [寒冰射手](https://wiki.biligame.com/pvzrh/寒冰射手) |
| `PolevaulterZombie` 撑杆僵尸 | 记录第一次翻越普通植株、遇高耸植株、落地后的速度与再遇障碍。分别测普僵和融合撑杆，避免高坚果的判定被植物名代替。 [撑杆僵尸](https://wiki.biligame.com/pvzrh/撑杆僵尸) |
| `PaperZombie` 读报僵尸 | 报纸损毁时进入移速变化阶段。平射与非平射命中分别观察本体和报纸。 [读报僵尸](https://wiki.biligame.com/pvzrh/读报僵尸) |
| 潜水僵尸 | 移动时潜水，攻击时上浮。记录直射、投掷和范围伤害在两个阶段的命中，及停止啃咬后重新下潜。 [潜水僵尸](https://wiki.biligame.com/pvzrh/潜水僵尸) |
| 水路的普僵/路障/铁桶，及盲盒类 | 同一种从陆和水入场两次。比较泳圈形态、附着道具、是否进入候选行及入水后体型与目标可达性。换线和手套落点另测。 [地图特性](https://wiki.biligame.com/pvzrh/机制/地图特性) |
| `SunFlower` / `TwinFlower` 向日葵与双子向日葵 | 4.1 数值表的基础生产间隔分别为 25 秒、20 秒。Wiki 记单枚与双枚产出。普通关测两株向日葵融合后是否立刻重置计时。IZ 用 §7 的死亡掉落口径。 [向日葵](https://wiki.biligame.com/pvzrh/向日葵) · [双子向日葵](https://wiki.biligame.com/pvzrh/双子向日葵) |
| `LilyPad` 睡莲及衍生物 | 图鉴有染色并周期生成或融合载荷的分支。查 `ChangeSprite`、`SummonUpdate`、`MixUpdate`。测试同一格空载、已有可融合对象、已有不可融合对象三种情况。 [睡莲](https://wiki.biligame.com/pvzrh/睡莲) |
| `Pumpkin` 南瓜与 `Umbrellaleaf` 叶子保护伞 | 南瓜连同内株测试本体、外壳及溅射，修补试血量阈值两侧。保护伞在相邻行、列比对篮球、投掷樱桃和蹦极三个目标类型。 [南瓜](https://wiki.biligame.com/pvzrh/南瓜) · [叶子保护伞](https://wiki.biligame.com/pvzrh/叶子保护伞) |
| `Magnetshroom` 磁力菇、`Garlic` 大蒜 | 磁力菇按 `SearchZombieWithIron → AttrackItem → ConsumeIron` 验索敌、剥离、铁器回收和再次吸附。大蒜用陆地边路、泳池相邻、屋顶/河道同一组靶子测换行和啃咬结算。 [磁力菇](https://wiki.biligame.com/pvzrh/磁力菇) · [大蒜](https://wiki.biligame.com/pvzrh/大蒜) |
| `DriverZombie` 雪橇车僵尸、`Caltrop` 地刺 | 比较车辆与普通单位碰到地刺的损伤、地刺是否消耗、冰道残留时间，以及火爆辣椒对冰道和车辆两个目标的结果。 [雪橇车僵尸](https://wiki.biligame.com/pvzrh/雪橇车僵尸) · [地刺](https://wiki.biligame.com/pvzrh/地刺) |
| `Gargantuar` 巨人、`BungiZombie` 蹦极、`JackboxZombie` 玩偶匣 | 巨人重点是接触判定、锤击、血量门槛与小鬼投放。蹦极看目标标记、降落、能否被伞拦与阵营。玩偶匣看磁吸、冻结延时和爆炸的植物/魅惑目标。 [巨人僵尸](https://wiki.biligame.com/pvzrh/巨人僵尸) · [蹦极僵尸](https://wiki.biligame.com/pvzrh/蹦极僵尸) · [玩偶匣僵尸](https://wiki.biligame.com/pvzrh/玩偶匣僵尸) |

## 7. 我是僵尸（IZ）

- **布阵与目标〔APK 配置、APK 逻辑〕**。 `Board.InitIZSettings` 创建 `BrainManager`、加载自定义数据、设置红线和预设植物。脑子初始 300 HP，`Zombie.AttackBrain` 每次按当前攻击值扣血，`Brain.DieEvent` 在脑子死亡时触发，`IZVictory.Check` 检查脑子集合。Lua 已为每路保存血量并逐口扣血。 [IZ 数值](fusion-4.1-numbers.md#3-阳光传送带道具与-iz)
- **红线和僵尸卡〔APK 配置、MuMu 对局〕**。`InGameUI_IZ.GetCustomIZData` 读取卡池，`Board.SetRedLine` 设置红线。Lua 已按 `101` 的运行时规则将普通卡的线左输入钳制到同一路红线列，蹦极及黄金蹦极保留点击列。数值表 `cost/cd` 是卡价和冷却的起点，卡池之外的单位不可因为可生成而自动开放。各章推荐难度同为 0。 [落点与卡价对照](fusion-4.1-numbers.md#iz-101-光茵荏苒对局样本)
- **吃植物掉阳光〔APK 逻辑〕**。 `Plant.Die` 在 IZ 且命中允许的死亡原因时调用 `GiveSunInIZ`。向日葵掉落 8 枚普通阳光，双子向日葵掉落 12 枚，每枚 25。其他植物按 `dropSunPerPlant` 掉落，值为 0 时无掉落。字段有值的两关是 `310`（3 枚）和 `602`（4 枚）。Lua 已应用到啃咬和僵尸子弹击杀，落地后自动入账。逐关验收时记录掉落、入账及碾压、偷取等死亡路径。
- **预置属性〔APK 配置〕**。92 关共 3,229 条 IZ 植物预置。14 条有非缺省 `theLilyType`（5 关），131 条有非零 `theAttributeCount`（46 关），22 条有非零 `towards`（2 关）。这些字段没有进入现项目的 `izPlants` 投影。对照具体关卡核对承托类别、属性含义及朝向。`thePlantStage`、`theLevel`、`upgradeType` 在这批数据里均为 0。单条 `hp` 要确认是开场当前血量、上限还是两者，尤其是能回血或分段的植物。
- **资源耗尽〔待测〕**。在还剩地面阳光、僵尸正在启动技能、可用零费卡或有一条路还可达时，记录客户端会否立即退出战斗。Lua 在场上僵尸和阳光都已清空、存量低于最低卡价时判败。原版失败、重试、手套与割草机规则需要分别验明。

[我是僵尸专区](https://wiki.biligame.com/pvzrh/Iz)

## 8. 按关验收顺序

1. 从[逐关排查表](fusion-4.1-level-audit.md)选项目 ID，用 APK TextAsset 基名定位同一个关卡。先采样难度、棋盘边界、初始阳光、卡池与预置状态，记录显示与逻辑的起点。
2. 复测影响一组关卡的共用机制。优先用夜间 0 阳光关复核自然天降，用普通配方关的弱/强两种防守验证提前出波，用带非零初始阳光的传送带关定位覆盖关系。IZ 先验向日葵、双子向日葵、普通植物的三种收益，再核红线、附加属性和胜负。
3. 写下本关的教学或解题目标。按[实体索引](fusion-4.1-unit-reference.md)查页面、基础数值、可获得方式。遇到同机制的多个变体，先写一个共用对照，再为分支写独立验收点，确保能指出差异究竟发生在哪一步。
4. 记录一条成功路线和一条会失败的近邻路线。普通关用出怪队列、候选/行和波次事件作为观察点。IZ 用动作、脑子与余量。融合关用材料状态、融合事件及目标形态。随机机制录多局或多种种子，区分不变量和分布。项目 60 Hz 锁步用相同输入重放校验。
5. 复查个体和关联关。能构建、跑 1800 tick 或通过自动打法，只说明现有模拟具备某可运行路径。完成条件包括实测证据、差异定位、单机制回归以及已验证的本关事件序列。

### 静态取证位置

这些地址对应本页 SHA-256 的 ARM64 ELF 虚拟地址，重编包后使用方法名定位。用 metadata v31 的程序集、方法 token 和 ELF relocation 对应 `Assembly-CSharp.dll` 的方法指针，结构可参考 [Il2CppDumper](https://github.com/Perfare/Il2CppDumper)。

| 方法 | 地址 | 可核对的判定 |
| --- | --- | --- |
| `MapData_cs.SceneSettings` | `0x2467530` | 场景标记与初始参数写入。跳表从 scene ID 1 起，`Night`、`BigPool`、`River`、`MidMap` 的入口分别为 `0x24676b8`、`0x24680dc`、`0x246857c`、`0x24676cc`。 |
| `BoardConfig..ctor` | `0x255ce60` | 默认间隔、手套、带和防具/僵尸倍率起点 |
| `Board.LevelUpdate` / `Board.NewZombieUpdate` | `0x2086c78` / `0x208af3c` | 自然阳光门槛、在场血量、提前波、旗帜波 |
| `InitZombieList.InitZombie` / `GetPoint` / `PickZombie` | `0x242ae7c` / `0x242d6f4` / `0x242d018` | 候选、预算入口与加权 |
| `BoardSpawner.SummonZombies` / `HandleRiverTerrain` | `0x209fbd4` / `0x20a0c14` | 地形分发、合法路线、选行 |
| `ConveyManager.GetCardType` / `NewCardUpdate` | `0x2378b34` / `0x2378434` | 选择与补充卡牌 |
| `CreatePlant.CheckMix` / `MixData.TryGetMix` | `0x20618cc` / `0x20f0de0` | 融合分派、查表 |
| `Board.InitIZSettings` / `IZVictory.Check` | `0x2085900` / `0x2532ce0` | IZ 模式初始化和胜利 |
| `Plant.Die` / `GiveSunInIZ` / `CoinSun.SetCost` | `0x20da29c` / `0x20dab2c` / `0x20598e8` | IZ 死亡掉落与阳光面额 |
