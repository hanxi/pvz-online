# 融合版 4.1 运行时覆盖与事件记录

现有资料足够修正已定位的共用规则，逐关验收仍需要关卡生效条件和实战分支证据。下面的运行时读取与取证均使用 [同一份 4.1 APK](fusion-4.1-numbers.md#取证结果) 的 `PVZ 4.1 Test` 实例。

## 覆盖情况

| 范围 | 已核对 | 尚缺的证据 |
| --- | --- | --- |
| 204 个配方关 | 在原版游戏线程调用 `ExploreDataManager.GetExploreData`，取到全部 204 个已编号对象。逐字段比对 **3,167** 个显式顶层字段，卡池、候选僵尸、提示和预置也按原列表顺序比对。所有输入一致，浮点按 APK 的单精度表示核对。 | 每关的实际开局覆盖、出怪轨迹、特定单位与特殊机制。相同输入字段可以共用已验证的初始化逻辑，实战记录仍按样本标注。 |
| 92 个自定义 IZ | 通过原版 `InGameUI_IZ.GetCustomIZData(string)` 取到全部 92 个对象。比对 **736** 个运行时可映射的显式顶层字段，以及 **3,229** 条预置里的 **37,287** 个显式子字段。当前快照的 `308` 卡池因重复 JSON 键而与运行时不同。`506` 的文本 `references` 在 `IZData` 中无对应字段。 | 地形与特殊卡的落点、特殊死亡原因与正数掉落字段、失败条件和各关解法。 |
| `100093` | TextAsset `level1` 使用 `CustomLevel=11`、编号 `1`、地图 `1`、最大波数 `20`、普僵候选。4.1 的 `LevelType` 枚举另列 `Advanture=0` 和 `NewAdvanture=8`。 | 需要通过自定义关入口追该资源的实际使用路径。已录的冒险 1-1 可作为白天冒险教程样本。 |
| 单位规则 | 基础数值表和单位索引已覆盖项目关卡引用。本轮复核了普通出怪、配方初始化、传送带、手套初始化和 IZ 的实际调用。 | 逐实体技能时序、弹道与命中、状态叠加、模式特例、非整旗尾波及最终胜负事件。 |

APK 是 Unity IL2CPP 构建。用 Il2CppDumper v6.7.46 恢复了 68 个程序集的类型和方法索引，首个程序集 `Assembly-CSharp.dll` 有 4,638 个类型定义。生成的 C# 声明记录签名、字段偏移和地址。执行体位于 `libil2cpp.so`，下文结论结合 ARM64 指令及游戏实际调用。 [Il2CppDumper v6.7.46](https://github.com/Perfare/Il2CppDumper/releases/tag/v6.7.46)

在隔离测试实例内临时用 ADB 启用 MuMu 的调试权限，Frida 17.31.1 连接 **ARM64 转译侧**。测试实例安装包的 SHA-256 与本地 APK 一致。跟踪记录传参、对象字段和返回值，动作由 ADB 点击正常游戏界面发起。遍历关卡目录时，在游戏线程调用原有两种读取函数。IZ 键取 TextAsset 名中 `CustomIZ` 后的部分，保留全角标点。 [Frida Android 转译侧说明](https://frida.re/news/2021/02/10/frida-14-2-released/#realms)

## 冒险选卡冷却

- `CardUI` 实例的 `CD` 和 `fullCD` 分别位于 `0x44` 和 `0x48`，`Mouse.theCardOnMouse` 位于 `0x58`。普通种植成功路径在 `Mouse.TryToSetPlantByCard` 的 `0x2320930–0x2320974` 读取当前手上的卡并写它的 `CD`。种植另一张同类卡时，写入目标随 `theCardOnMouse` 改变。
- `CardUI.CDUpdate` 在 `0x20529b8–0x2052a04` 推进当前实例的 `CD` 并与该实例的 `fullCD` 比较。普通主卡和副卡分别计时。融合、免费冷却及模式专用分支另有条件，本次对照针对普通种植。Lua 用卡槽编号保存这份状态。

## 冒险教学与波次暂停

`Board.NewZombieUpdate` 在 `0x208b090–0x208b094` 检查 `eventWaveCountdownPaused`。暂停时在 `0x208b0f4–0x208b114` 的倒计时扣减之前返回。冒险 1-1 的实测先等种植向日葵，后续还能观察到融合教学和补卡。Lua 在双卡教学路径完成机枪射手融合后开启项目的首波倒计时，等待期间继续结算阳光。 [冒险 1-1 实测](fusion-4.1-numbers.md#冒险-1-1-对局样本) · [冒险第 1 关](https://wiki.biligame.com/pvzrh/冒险模式_第1关)

## 冒险入门豌豆与阳光弹

| 4.1 ARM64 方法 | 核对结果 |
| --- | --- |
| `PeaSunFlower.Update` `0x210e3b0` | 先走通用射手更新，植物活动时再调用独立的阳光生产函数。数值资产给出 30 伤害、1.5 秒攻击间隔、25 秒生产基数。 |
| `PeaSunFlower.PeaSunProduceUpdate` `0x210e3e4` | 每次到期时以生产基数加整数随机 `Range(-2, 3)` 重置计时，实际取 −2 到 2。启动亮度效果后以 0.5 秒延时触发产出。Lua 先落地循环间隔，首产计时暂用项目的 7 秒。 |
| `PeaSunFlower.Shoot1` `0x210e4a4` | 创建类型 8 的小阳光豌豆。每次发射先将植物计数加 1，第三发将其清零，并把子弹计数标记为 3。 |
| `Bullet_smallSun.HitZombie` `0x203e3a0`，`HitLand` `0x203e4fc` | 两条命中路径都检查子弹标记等于 3，再创建类型 13 的太阳道具，对应 5 阳光。触发时点跟随子弹命中或落地。 |
| `SplitPea.Shoot1` `0x2207004`，`Shoot2` `0x2207154` | 反向发射使用移动方式 7 `Split_left`，正向发射沿用基础豌豆弹。Lua 用当前画面左缘反弹，普通豌豆额外的连发间距沿用项目弹道几何。 |

### 毁灭大喷菇的手动喷击

| 4.1 APK 入口 | 行为 |
| --- | --- |
| `Mouse.LeftClickWithNothing` `0x232544c–0x2325488` → `DoomFume.Shoot` `0x21c2ee0` | 空手点击正常状态的毁灭大喷菇触发射击，锁定本次动作并立刻开始 30 秒属性倒计时。 |
| `DoomFumePrefab` 73108、数据资产 195544、`CreatePlant.SetPlant` `0x205fbcc–0x205fbec` | 普通预制体起始状态为 0，属性倒计时为 0，可在融合后直接点击。创建时将数据资产的 1800 点攻击力写入实例。 |
| 控制器 6842 的 `shoot` 片段 5106、`DoomFume.AnimShoot` `0x21c2f60` | 动画在 0.35 秒播放喷击效果并结算伤害。射击片段在约 1.36 秒开始切到休息动作。倒计时归零后由 `AttributeEvent` `0x21c2e8c` 触发待机。 |
| `DoomFume.AttackZombie` `0x21c318c`、`Plant.SearchUniqueZombie` `0x20ddc90` | 只命中本行且横坐标不小于植株的合格敌人。目标过滤排除已魅惑、飞行、潜水、掘地及多种跳跃或蹦极状态。伤害类型为 `NormalAll`，二类防具与其后的防具或本体分别承伤。 |

Lua 从已有卡槽消耗两张材料卡完成双向融合，手动喷击沿用项目的 60 Hz 时钟和现有喷击特效。首次进入第 16 关时用项目提示说明融合与操作，关闭后开始战斗。射击烟雾在原版中的演出及特殊僵尸的碰撞边界待实机比对。 [毁灭大喷菇](https://wiki.biligame.com/pvzrh/毁灭大喷菇) · [冒险第 16 关](https://wiki.biligame.com/pvzrh/冒险模式_第16关)

### 冒险第 28 关复测

Windows 的独立 MuMu 测试实例使用 `advLevel=28`、`advZhouMu=1` 的既有测试档。在主菜单显示第 4 章第 1 关，进入后 HUD 显示冒险第 28 关、难度 2、150 初始阳光。ADB 的 960×540 截图确认场景为六行雾夜泳池，出怪图鉴列出普通僵尸、路障僵尸和旗帜僵尸。两次实战截图的进度条均可见两枚红旗标记，Wiki 的关卡页记录一旗。该测试档曾使用游戏的通关功能预置完成标记，需结合读档时的周目修正判断。 [第 28 关](https://wiki.biligame.com/pvzrh/冒险模式_第28关)

### 经典冒险的波数和周目

4.1 ARM64 的 `WaveManager.GetMaxWave`（`0x24a22b8`）先查关卡注册表。经典冒险（`LevelType=0`）的默认分支调用 `InitAdvWave`（`0x24a24e4`）。第 4–45 关从 `0xcbed24` 的整数表读取波数，第 1–3 关默认 10 波。第 28 关对应表值 10。该方法在 `advantureZhouMu > 1` 时固定加 10，第三周目仍只加 10。 `InitZombieList.InitZombie` 将结果写入 `Board.theMaxWave`，`LevelProgress.WaveFlagCount`（`0x23a0cfc`）在常规进度条分支中以每 10 波一旗计算。按默认分支，第 28 关首轮 10 波一旗，后续周目 20 波两旗。

| 首轮默认波数 | 默认旗数 | 关次 |
| --- | --- | --- |
| 10 | 1 | 1–3、10–12、19–20、28–29、37–38 |
| 20 | 2 | 4–6、13–15、21–22、30–31、39–40 |
| 30 | 3 | 7–9、16–18、23–24、32–33、41–42 |
| 40 | 4 | 25–27、34–36、43–45 |

逐关读取 Lua 首轮战斗计划后，第 27 关已修正为四旗。第 3 关的 Wiki 资料记两旗，Lua 沿用两旗。这一关仍待用首轮实战核对最终生效的波数。其余 44 关的旗数与 APK 默认分支一致。 [第 3 关](https://wiki.biligame.com/pvzrh/冒险模式_第3关) · [第 27 关](https://wiki.biligame.com/pvzrh/冒险模式_第27关)

`SaveInfo.LoadPlayerData` 先从文件读入 `advZhouMu`。在 `0x2340784–0x23407d8`，若 `advLevelCompleted[45]` 已设置且当前周目不大于 1，内存中的 `advantureZhouMu` 会被写成 2。预置终关通关标记的测试档因此可在文件仍记为 1 时加载二周目波数。第 28 关的首轮实战应使用未标记终关通关的测试档核对。

### 冒险传送带

`ConveyManager.GetCardPool` 在 `0x2372e48–0x2372e5c` 按经典冒险关号分流。三个分支的列表顺序如下，重复项分别参加抽选。

| 关次 | 补卡间隔 | 卡池枚举值 |
| --- | --- | --- |
| 27 | 3 秒 | 12、12、13、14、14、18、16、17、15、3 |
| 36 | 4 秒 | 12、19、23、23、21、20、20、22、24、10、25 |
| 45 | 3 秒 | 27、28、32、26、30、27、28、32、26、30、27、32、10、16 |

`ConveyManager` 构造时把已等待时间设为 10 秒、间隔设为 4 秒。第 27 和第 45 关在 `0x2375b14–0x2375b18` 写入 3 秒，第 36 关留用 4 秒。首个游戏更新立即发卡。发卡后等待时间归零。`CardUpdate` 在 `0x23780b4–0x23780e4` 仅在带上不超过 12 张时执行发卡更新，因此上限为 13 张，满带期间暂停计时。 [第 27 关](https://wiki.biligame.com/pvzrh/冒险模式_第27关)

`GetCardType` 在 `0x2378d3c–0x2378e24` 均匀抽一个列表位置。带上已有 `n` 张同种卡时，以 `min(n, 3) / 3` 的概率删除本次抽选候选里的全部同种条目并重抽。若候选用尽，发出最近抽到的卡。下一次发卡从完整列表重新开始。Lua 在三个经典冒险传送带关采用上述规则。卡片直接在 HUD 上出现，位置由项目的紧凑卡槽布局决定。

### 迷雾的照亮范围和回流

`FogMgr.Light`（`0x2070340`）先查 `TypeMgr.IsSmallRangeLantern`，再查 `TypeMgr.IsPlantern`。类别来自 APK 的植物数据资产，也保存在仓库的 `data/client/plant-stats.json`。火炬类和小路灯类都调用 `InTorchRange`（`0x20707d8`），照亮本格及上下左右。路灯类调用 `InLanternRange`（`0x20708a8`），同行及相邻行左右各照亮三格，隔一行左右各照亮两格。每团的透明度在 `FogBlock.Update`（`0x206fcd8`）按每游戏秒 1 增减，上下限为 1 和 0。基础路灯花的光照等级是另一条路径，持续为周围九格各加一级。 [路灯花](https://wiki.biligame.com/pvzrh/路灯花)

`Blover.AnimBlow` 在 `0x2118118` 调用 `FogMgr.Blown`。迷雾组的正常横坐标是 Unity 的 `x=2`，吹散后移向 `x=12`，速度参数为 20 单位/秒。三十秒计时到点后整组移回 `x=2`，速度参数为 1 单位/秒。从静止开始完整推开和滑回分别耗时 0.5 秒和 10 秒。平移时间按剩余距离除以速度计算，位置使用三次缓动。再次吹散会停止回流并重置计时，已移动的距离保留。Lua 用每格 1.35 Unity 单位换算横移，雾团外观沿用项目自绘图层，透明度按 16 档绘制。 [三叶草](https://wiki.biligame.com/pvzrh/三叶草)

### 磁力菇的吸取和消化

`Magnetshroom` 构造函数（`0x214b57c`）设置圆形查询半径 4 Unity 单位、行差上限 2、消化时间 15 秒。`SearchZombieWithIron`（`0x214deb8`）从碰撞查询的结果中吸走第一件符合条件的装备，已架设的梯子也可吸取。Lua 用棋盘坐标判断范围，并按距离选择。Unity 的碰撞体边缘和多目标返回顺序仍待实机对照。

`TryAttrackZombie`（`0x214e1f4`）依次检查一类防具、二类防具、独立装备。分层拆除会保留其他护甲的韧性，铁桶读报的报纸和武装铁桶豌豆的铁门都能留在场上。铁桶坚果和橄榄高坚果失去头部防具时触发死亡（`0x214e3fc–0x214e49c`）。吸取弹跳杆和玩偶匣走独立装备分支。机械巨人取下头颅时本体当前韧性取原值与最大韧性三分之一的较小值，三分之一按整数截断（`0x214e58c–0x214e5bc`）。 [铁桶坚果僵尸](https://wiki.biligame.com/pvzrh/铁桶坚果僵尸) · [橄榄高坚果僵尸](https://wiki.biligame.com/pvzrh/橄榄高坚果僵尸) · [机械巨人](https://wiki.biligame.com/pvzrh/机械巨人僵尸)

`AttrackItem` 在 `0x214ebd0–0x214ebdc` 写入消化倒计时。`Plant.UpdateAttributeCountdown` 在倒计时归零时触发属性回调，`SeaMagnet.AttributeEvent`（`0x216b078`）在回调中累计消化次数，第三件消化完毕后才写入 10 秒，作用于第四件及以后。`Fertilize.Upgrade`（`0x230bec8–0x230bee0`）把正数倒计时限制在 0.5 秒以内，完成回调仍由计时器触发。铁桶的拾取与融合见下节。 [磁力菇](https://wiki.biligame.com/pvzrh/磁力菇) · [海磁力菇](https://wiki.biligame.com/pvzrh/海磁力菇)

### 流光磁力菇的光照和光爆

`LanternMagnet.MagnetUpdate`（`0x21415d4`）在消化计时归零后调用 `SetRange`（`0x2141618`），按当时的光照等级选择吸取半径与下一次消化时间。吸取沿用基础磁力菇的范围查询，并检查目标行差。光照变化会影响下一次吸取。

| 光照等级 | 查询半径（Unity 单位） | 最大行差 | 消化时间（秒） |
| --- | --- | --- | --- |
| 0 | 2 | 2 | 15 |
| 1 | 5 | 3 | 11 |
| 2 | 6 | 4 | 7.5 |
| 3 及以上 | 7 | 5 | 5 |

`AttrackItem`（`0x21416bc`）在二级光照起以铁器吸取位置为中心，查询半径 1 Unity 单位，向同一行可攻击的地面敌人造成 200 点穿过二类防具的伤害。Lua 以僵尸或梯子的棋盘坐标为中心，并用已有闪光表现光爆。流光磁力菇的关卡资源使用 `LaternMagnet`，APK 类型名为 `LanternMagnet`。它按小路灯分类照亮本格及上下左右，附近的路灯花提供吸取所需的光照等级。 [流光磁力菇](https://wiki.biligame.com/pvzrh/流光磁力菇)

### 磁力三叶草的吹风和全场吸取

磁力菇与三叶草可双向融合。`MagnetBlover.Start`（`0x214ac08`）把首次吸取的倒计时设为 0.5 秒，并将后续消化时间设为 1 秒。APK 中控制器 `MagnetBlover` 的 `blow` 动画（pathId 3990）在 0.383333 秒调用 `AnimBlow`。该方法调用 `FogMgr.Blown`，对飞行中的僵尸添加吹风效果，并安排吹风后 10 秒退场。Lua 在第 23 帧触发吹风，僵尸的吹风反应沿用当前三叶草的结算方式。 [磁力三叶草](https://wiki.biligame.com/pvzrh/磁力三叶草)

`SearchZombieWithIron`（`0x214b03c`）按战场僵尸列表顺序寻找第一件可吸取的敌方装备，列表中无目标时搜索已架设的扶梯。Lua 的梯子以格号从小到大选取。目标充足且不加速时，可在 0.5、1.5 至 9.5 秒共吸十次。`ConsumeIron`（`0x214b3f4`）调用 `Bucket.DropFromMagnet` 将吸附的铁器放回战场，Lua 已接入其中的铁桶、铁门和普通扶梯。

### 铁桶的掉落和使用

4.1 ARM64 的 `Zombie.BodyTakeDamage` 在 `0x22d2b0c–0x22d2b40` 比较剩余本体韧性和最大值的三分之一，严格低于阈值时调用掉头事件。`BucketNutZ.LoseHeadEvent`（`0x225757c`）调用 `DropArmor`（`0x225758c`）。`IronPeaZ.LoseHeadEvent`（`0x2274bd0`）也有掉桶分支。Lua 按扣除剩余防具后的血池计算本体韧性，每个目标至多掉一次桶。灰烬伤害、跳砸和吞噬可破坏铁桶。普通铁桶僵尸的铁桶可磁吸。 [铁桶坚果僵尸](https://wiki.biligame.com/pvzrh/铁桶坚果僵尸) · [铁桶豌豆僵尸](https://wiki.biligame.com/pvzrh/铁桶豌豆僵尸)

`Bucket.Update`（`0x206e2b4`）在可过期时累计存在时间，4 秒开始闪烁，8 秒销毁，手持期间可以继续使用。桶吸附在磁力菇上时可直接拾取，磁力菇的消化倒计时继续走。普通磁力菇消化完会销毁铁桶，磁力三叶草则经 `Bucket.DropFromMagnet`（`0x206e00c`）把桶放回场上。`Magnetshroom.DieEventMustExecute`（`0x214f478`）也会解除吸附。Lua 放回铁桶时按棋盘坐标落地并重新计 8 秒，弹跳横向偏移按来源编号确定。

`Bucket..cctor`（`0x206eeac`）登记的普通铁桶配方见下表。`Plant.UseItem`（`0x20df568`）在目标格生成融合体。Lua 中点击铁桶后点目标格即可融合，保留承托和外壳，无需阳光。铁桶坚果、铁桶南瓜可用铁桶回复最大韧性的 50%，其余已接入的铁桶融合体回复 500，回复以最大韧性为限。其他铁器的拾取、融合与第 8 关原有教学流程待继续核对。 [铁桶](https://wiki.biligame.com/pvzrh/铁桶)

| 材料类型 | 结果类型 | Lua |
| --- | --- | --- |
| `PeaShooter` | `IronPea` | 已接入 |
| `PeaPuff` | `IronPuff` | 已接入 |
| `Squash` | `IronSquash` | 已接入 |
| `WallNut` | `IronNut` | 已接入 |
| `MagnetPumpkin` | `IronPumpkin` | 已接入 |
| `MagnetStar` | `IronStar` | 已接入 |
| `MagnetCorn` | `IronCorn` | 已接入 |
| `MagnetCabbage` | `IronCabbage` | 待纳入运行时实体 |
| `MagnetFume` | `IronFume` | 已接入 |
| `MagnetDoom` | `BucketDoom` | 待纳入运行时实体 |
| `MagnetMelon` | `IronMelon` | 已接入 |

### 橄榄帽的掉落和使用

- 普通橄榄球僵尸本体 270 韧性，一类防具 1400 韧性。4.1 的 `ZombieFootball.FirstArmorFall`（`0x22ed398`）在一类防具耗尽时激活掉帽粒子并设置碰撞面。橄榄高坚果僵尸本体 270 韧性，一类防具 4400 韧性。它在本体韧性低于 90 时由 `TallNutFootballZ.LoseHeadEvent`（`0x22a1738`）调用 `DropArmor`（`0x22a1748`），生成可拾取的帽子。高难度按缩放后的最大本体韧性计算。灰烬斩杀、压扁和吞噬路径可抑制掉落。 [橄榄帽](https://wiki.biligame.com/pvzrh/橄榄帽) · [橄榄高坚果僵尸](https://wiki.biligame.com/pvzrh/橄榄高坚果僵尸)
- `Magnetshroom.TryAttrackZombie` 的分支 `0x214e3b8` 和 `0x214e3fc` 均生成可拾取的橄榄帽。前者只拆下普通橄榄球僵尸的防具，后者还会使橄榄高坚果僵尸死亡。落地的道具沿用铁器计时，4 秒开始闪烁，8 秒过期。
- `Items/Helmet` 使用通用 `Bucket` 组件，`Bucket.Use` 会调用 `Plant.UseItem`。橄榄帽用在橄榄高坚果上按最大韧性回复，封顶 16000。其他符合通用修补条件的植物回复 500。Lua 用现有装备交互，融合保留承托与外层植物。 [橄榄帽配方](https://wiki.biligame.com/pvzrh/橄榄帽/融合配方)

| 4.1 材料 | 结果 | Lua |
| --- | --- | --- |
| `TallNut` | `TallNutFootball` | 已接入 |
| `GatlingPea` | `HelmetGatling` | 已接入 |
| `IronFume` | `HelmetFume` | 已接入 |
| `UltimatePortalSniper` | `UltimateHelmetGatling` | 待纳入运行时实体 |

其余橄榄帽来源仍需逐个核对。Lua 使用项目的铁器弹跳轨迹，橄榄高坚果僵尸的破甲造型暂用现有骨架。

### 忧郁菇与寒冰高坚果僵尸

- 忧郁菇的 4.1 配表条目 195628 给出 125 阳光、30 秒卡牌冷却、300 韧性和约 1.9 秒攻击间隔。动画控制器 6538 的攻击片段 4327 在 0.6、0.8667、1.1333、1.4 秒调用 `AnimShoot`。每次由 `GloomShroom.AttackZombie`（`0x21cb738`）在 2 Unity 单位的圆内重查地面敌人，行差上限 1，伤害类型 `NormalAll`。Lua 按 60Hz 的第 36、52、68、84 帧结算，攻击半径用草坪坐标近似客户端碰撞查询。 [忧郁菇](https://wiki.biligame.com/pvzrh/忧郁菇)
- `TallIceNutZ.SetCold`（`0x22a10d8`）与 `SetFreeze`（`0x22a10f0`）均要求等级至少 1 才转交基础方法，破甲前后共用此检查。普通冰豆经 `Bullet_snowPea.HitZombie`（`0x203ef60`）加 10 点冻结值并结算伤害。满值时清零并提高后续阈值，普通冻结仍被抵抗。`BoardAction.CreateFreeze`（`0x209b50c–0x209b514`）在伤害和冻结之前跳过这一类型。Lua 已覆盖第 18 关可用的基础冰系攻击，高等级冻伤来源仍按各实体的实现进度接入。 [寒冰高坚果僵尸](https://wiki.biligame.com/pvzrh/寒冰高坚果僵尸)
- `BoardAction.FireLineDamage.MoveNext`（`0x209d398–0x209d3d8`）对该类型用 `TotalFirstHealth`（`0x22d8ce0`）的三分之一向下取整。`TotalFirstHealth` 读取最大本体与一类防具韧性，基础伤害为 `(270 + 2200) // 3 = 823`。招式优先扣除一类防具的剩余韧性。Lua 保留现有僵尸骨架，破甲时的材质切换待接入。
- `Zombie.AddfreezeLevel`（`0x22e2d40–0x22e2d8c`）达到阈值时以 100 为步长提高下一次冻结阈值，基础队列可升至 1000。Lua 当前的全局上限为 400，长时间反复冻结的行为仍待对齐。

### 染色睡莲

- `LilyPad.FixedUpdate`（`0x2148588`）调用 `MixUpdate`。同格植物的类型在 `0x214801c–0x21480e0` 经分类和白名单检查后写入睡莲的载荷字段，再调用 `ChangeSprite`。白名单包含向日葵、坚果、大喷菇、毁灭菇、窝瓜、三线射手、火爆辣椒和火炬树桩。第 19 关已经能带入前四项。 [睡莲](https://wiki.biligame.com/pvzrh/睡莲) · [冒险第 19 关](https://wiki.biligame.com/pvzrh/冒险模式_第19关)
- 普通染色睡莲由 `SummonUpdate`（`0x2147c9c`）累加 `deltaTime × growSpeed`。严格超过 90 时清零计时，再用载荷类型向原格发起一次 `CreatePlant.SetPlant`。Lua 在空位产出新株，有匹配配方时融合，失败时也重计。默认速度为 1。通过 `AdvantureData.GetResult(Pool1, First)` 的星辉冒险奖励检查后，4.1 的静态值额外增加 0.2，对应约 75 秒达到阈值。这项星辉奖励暂未接入 Lua。 [睡莲](https://wiki.biligame.com/pvzrh/睡莲)
- 毁灭菇载荷走 `DoomUpdate.MoveNext`（`0x21486c4`）。先等待 90000 毫秒，其后每 1000 毫秒抽取一次。给定同类列表中有 `N` 株毁灭菇载荷睡莲，单株抽中阈值为 `0.005 / N`，在 `0x2148c68–0x2148ce0` 比较后决定是否尝试在原格生产毁灭菇。`BoardAction.SetPit`（`0x209a4c8–0x209a4e8`）在水路创建睡莲。`MixUpdate` 的 `0x2148038–0x2148080` 清除同格不兼容的普通载荷，`0x2148324–0x2148368` 关闭碰撞。Lua 中毁灭睡莲免伤、无法铲除或移动，猫尾草卡和肥料可以替换它。 [睡莲](https://wiki.biligame.com/pvzrh/睡莲)
- Lua 用现有植物图标标记睡莲对应的载荷。自动融合覆盖当前战斗配方与已核对的常见载荷配方。巨型坚果等缺少运行时实体的融合产物及其他尚未接入的配方仍待补齐。

### 窝瓜与窝瓜坚果

- 普通窝瓜的 4.1 配表条目 195950 给出 50 阳光、30 秒冷却、300 韧性和 1800 伤害。预制体 70942 使用动画控制器 6721。跳跃片段 4824 在 0.55 秒调用 `AnimMove`，落地片段 4825 在自身第 20 帧调用 `AttackZombie`，在 1.5 秒调用 `Die`。这些时间分别从各自片段开头计。 `Squash.ActionOnZombie`（`0x2173c64`）使用 `DamageType.Squash` 结算。 [窝瓜](https://wiki.biligame.com/pvzrh/窝瓜)
- 窝瓜坚果的 4.1 配表条目 195954 给出 4000 韧性和 160 攻击伤害。预制体 51214、51217 使用控制器 6827，跳跃片段 5067 在 0.5 秒调用 `StartJump`，在第 70 帧调用 `AnimCrash`。`SquashNut.StartJump`（`0x21747ec`）关闭植物碰撞。`AnimCrash`（`0x217493c`）在半径 1 Unity 单位的圆内筛同路地面敌人，按压扁类型扣血并调用 `Zombie.Launch`。 [窝瓜坚果](https://wiki.biligame.com/pvzrh/窝瓜坚果)
- 普通窝瓜用偏右 0.5 Unity 单位、宽高各 3 的盒查询同路目标，选横向最近的一只。锁定时关闭盒碰撞并置无敌（`0x21736a8–0x21736dc`）。向左和向右观察片段均为 1.5 秒，在 5/6 处进入跳跃。跳跃 0.55 秒时从植物格列表摘除（`0x21732dc`），保留睡莲等其他层。起跳时按目标两次横坐标采样外推 0.5 秒的移动量。位移终点抬高 1.75 Unity 单位，移动为二次缓入缓出，基础速度 8 Unity 单位/秒。距离超过 2 单位时相应提高速度，使位移最多持续 0.25 秒（`0x21733b0–0x2173404`、`0x2173f1c–0x2173fb8`）。
- 跳跃片段长 70/60 秒，在 7/8 处切到落地片段。第 20 帧的砸击查询宽 1、高 3 Unity 单位的盒，筛同路地面敌人，允许砸中水下潜水僵尸。落地片段播够 1.5 秒后移除窝瓜。压扁伤害对比的是当前本体加一类护甲（`0x22dfa84`）。合计小于伤害则直接压扁，否则按 `NormalAll` 分别伤害二类防具和本体一侧的血池。
- 窝瓜坚果的跳跃片段为 100/60 秒。第 30–69 帧停止阻挡，仍保留格位，第 70 帧恢复碰撞并砸击同路地面目标。幸存的合格僵尸按 `Zombie.Launch` 原地抛起，普通僵尸初速 3.5、巨人初速 1.5 Unity 单位/秒，载具与首领免抛。抛起时横向刚体速度清零，下降到地面时恢复正常行动（`0x22e630c–0x22e644c`、`0x2014d10–0x20151f4`）。APK 的 `Physics2DSettings` 给出竖直重力 −9.81 Unity 单位/秒²，`TimeManager` 的物理步长为 0.02 秒。 [窝瓜坚果](https://wiki.biligame.com/pvzrh/窝瓜坚果)
- Lua 接入这两种植物的阶段时点及第 20 关的双向叠种融合。横向范围按棋盘每列 1.35 Unity 单位换算，命中使用实体位置，Unity 则按碰撞体重叠。普通窝瓜用项目现有的跳跃和落地骨架表现观察阶段与砸击动作。以上时点来自静态取证和 Lua 回归，缺少同帧实机录像对照。

### 三线射手与潜水僵尸

- 三线射手的常规卡花费 275 阳光，冷却 7.5 秒，韧性 300，单发伤害 20。`ThreePeater.SearchZombie`（`0x2214ae8`）筛正前方、本行及相邻行。`Plant.PlantShootUpdate`（`0x20dd440–0x20dd4ac`）每轮将 1.5 秒的基础间隔乘以 0.95–1.05 的随机系数，并在有目标时触发射击。控制器 6758 的 `shoot2` 片段 4920 在 0.5 秒调用 `AnimShoot`，默认状态速率 1.1，因此从进入射击状态到出膛约 0.455 秒。 [三线射手](https://wiki.biligame.com/pvzrh/三线射手) · [第 21 关](https://wiki.biligame.com/pvzrh/冒险模式_第21关)
- `ThreePeater.Shoot1`（`0x220f3b4`）同时产出本行和有效相邻行的弹丸。种在最上或最下行时，`0x220f534–0x220f550` 用 0.2 秒的延时调用 `ExtraBullet`，附加豌豆从本行出膛，横坐标比常规豌豆靠右 0.1 Unity 单位。侧弹从植株枪口起飞，使用 `MoveRight_threePeater`。`MoveWay_right2.PositionUpdate`（`0x204f41c`）将目标行地面上方 1 Unity 单位与当前高度的差乘以弹速作为纵向速度。Lua 以项目平射速度和行坐标换算轨迹，以进入目标行的高度判断碰撞资格。
- 潜水僵尸控制器 7069 在 `swim` 进入时调用 `Snorkle_in`（`0x201dba0`），将状态写为 7。发现啃咬目标后先播片段 5993 的 `uptoeat`，原长 50/60 秒，默认速率 0.75。进入 `eat` 才调用 `Snorkle_out`（`0x201dc08`）恢复地面目标状态。目标移除后播放 `backtoswim`，以原长 51/60 秒、默认速率 0.75 播到 94.53938% 时切回 `swim` 并重新下潜。上浮过程中失去目标时，上浮片段播完直接转入下潜。 [潜水僵尸](https://wiki.biligame.com/pvzrh/潜水僵尸)
- `eat` 片段 5989 长 2 秒，默认速率 1.5，片段时间 40/60 和 90/60 秒调用 `PlayEatSound`。该方法经僵尸的第 75 虚表槽对植物调用 `AttackPlant`（`0x22cb094–0x22cb0b0`）。每次啃咬 50，默认两次实际间隔约 0.556 秒，跨循环约 0.778 秒。Lua 以固定 60 Hz 推进阶段、伤害和可命中性。动作混合、弹丸碰撞边缘与双方首个接触帧仍待实机逐帧对照。

### 第 22 关水草弹教学

- 首周目 20 波。常规敌人池来自 `InitZombieList.AdvantureZombieTypeSpawn` 的第 22 关分支（`0x2436224–0x24362cc`），依次加入 0、2、3、5、14，对应普僵、路障、撑杆、读报、机械海豚僵尸（`SubmarineZombie`）。配表给机械海豚 1350 韧性、500 攻击，类别包含水路与载具。Lua 在原有波次时间轴的水路载具位置使用机械海豚。 [第 22 关](https://wiki.biligame.com/pvzrh/冒险模式_第22关)
- `TutorManager.TutorUpdate22`（`0x2250314`）先清指定的四格，再按零基列 1、2 和零基行 2、3 各放一株 `Threekelp`（植物枚举 1051）。换算为 Lua 棋盘第三、四行和第二、三列。当前 Wiki 写第二、四列，移植时以 APK 的四次 `CreatePlant.SetPlant` 参数为准。随后在第三行横坐标 9.9 Unity 单位创建一只机械海豚，将本体韧性及本体上限都写成 1,000,000，并打开僵尸韧性显示（`0x225055c–0x22505ec`）。 [第 22 关教学](https://wiki.biligame.com/pvzrh/冒险模式_第22关)
- 教学跟踪这只僵尸直至 Unity 判为已移除，随后等 4 秒进入收尾。`TutorOver`（`0x22522cc`）清除教学标记，把下一波倒计时设为 5 秒。
- `Zombie.SetKelped`（`0x22e3414`）在成功附加水草效果后读取旧 `kelpTimes`。旧计数达到 6 时追加本体上限加一类防具上限的 1% 贯穿伤害，旧计数达到 30 时再追加上述上限合计的 100%。陆地参数将伤害计算基数改为三分之一。两个档位判断都发生在计数加一前。首领提前返回，效果是否成功附加也会影响计数。这里应区分水草弹的附加伤害和普通缠绕水草拖拽。缠绕水草的 4.1 配表条目 196046 给出 25 阳光、30 秒冷却和 300 韧性。 [缠绕水草](https://wiki.biligame.com/pvzrh/缠绕水草)
- `Threekelp.AnimShoot` 同时发射三枚水草弹，邻行弹丸从侧向射口转入目标行，越过棋盘边界的侧向弹改为本行向前半个 Unity 单位。 `Bullet_kelp.HitZombie` 先结算 30 点直接伤害，随后只对水中目标调用 `SetKelped(2, false)`。 `KelpEffect` 叠加剩余时长，生效时移速系数为 0.5，失效后恢复，命中计数保留。 [三线水草射手](https://wiki.biligame.com/pvzrh/三线水草射手)
- `SubmarineZombie` 通过 `Zombie.CrashEntity` 处理植物碰撞。忽略地刺类，普通植物直接移除，抗碾压植物扣 500 韧性并使机械海豚后退 1 Unity 单位。火豌豆的爆溅无法伤到机械海豚。 [机械海豚僵尸](https://wiki.biligame.com/pvzrh/机械海豚僵尸)
- Lua 教学阵形为第三行第二、五列和第四行第三、五列，演示目标沿第四行入场。无操作回归中，第 31 次命中击毁演示目标，退场后暂停 4 秒，随后再等 5 秒出第一波。守关波次时间和行号由项目编排。三线水草射手目前使用立绘，水草弹借用豌豆精灵，拖拽沿用现有即时结算。

### 第 23 关雪橇车、冰道与火爆辣椒

- 首周目 30 波、三旗。 `InitZombieList.AdvantureZombieTypeSpawn` 第 23 关分支（`0x24362d0–0x2436394`）加入枚举 0、2、4、5、14、16，依次是普僵、路障、铁桶、读报、机械海豚、雪橇车。首次通关解锁地刺。Lua 的常规出怪时间和行号由项目编排。 [第 23 关](https://wiki.biligame.com/pvzrh/冒险模式_第23关)
- `DriverZombie..ctor` 在 `0x2260f40–0x2260f50` 把 `startSpeed` 和 `currentSpeed` 都设为 0.8。 `PositionUpdate`（`0x225fd60`）先把当前速度交给刚体，再在值大于 0.2 时加上 `-0.05 × deltaTime`。约 12 秒降到下限，源码所用的 1.35 Unity 单位每格对应起步约 0.593 格/秒和末速约 0.148 格/秒。Lua 用 60 Hz 战斗时钟计算这段速度曲线。 [雪橇车僵尸](https://wiki.biligame.com/pvzrh/雪橇车僵尸)
- `DriverZombie.CreateIceRoad`（`0x225fe3c`）用车体子物件的横坐标向左延伸同行冰道，每次把同行的 `fadeTimer` 写回 30。 `IceRoad.Update`（`0x207962c`）到期时把冰道边界重置至起点。 `IceRoadRule.Check`（`0x24a930c`）比较格子中心与该行冰道左缘。墓碑吞噬者与塔防版墓碑吞噬者跳过这项检查。Lua 以车辆横坐标和格中心近似冰道边缘，并用项目自绘冰面显示覆盖区域。
- 雪橇车的 `OnTriggerStay2D`（`0x2260884`）调用 `Zombie.CrashEntity`，后退参数为 1 Unity 单位。抗碾压植物承受 `500 × 僵尸等级`，基础雪橇车的等级为 1。 `Caltrop.KillCar`（`0x211ccd8`）和 `SpikeRock.KillCar`（`0x21718a0`）负责扎胎，基础地刺消耗，地刺王基础损耗 50。Lua 继续在接触帧结算扎胎。
- `Jalapeno.AnimExplode`（`0x20e7e74`）经 `BoardAction.CreateFireLine` 把同行冰道左缘重置。 `Jalapeno.OnCrash`（`0x20e7ed8`）直接调用爆炸动画事件。 `BoardAction.<FireLineDamage>d__6.MoveNext`（`0x209d198`）对三类冰车直接调用死亡分支，普通目标先解冻，再经 `Zombie.Charred` 结算灰烬伤害。自绘冰面的边缘、植物碰撞体和动画时间仍待 MuMu 实机复核。 [火爆辣椒](https://wiki.biligame.com/pvzrh/火爆辣椒)

### 第 24 关红温教学与雪橇冰车

- 首周目 30 波、三旗。 `InitZombieList.AdvantureZombieTypeSpawn`（`0x2436398–0x243645c`）依次加入普僵、路障、铁桶、铁门、机械海豚和雪橇冰车。 `BoardSpawner.AdjustRowForSpecialZombies`（`0x20a05e0–0x20a064c`）检查选中行的冰道左缘。冰道边界等于初始位置时，把候选编号 18 改为 16，由普通雪橇车入场造冰。Lua 在冒险波次中使用相同的替换条件。 [第 24 关](https://wiki.biligame.com/pvzrh/冒险模式_第24关)
- `TutorManager.TutorUpdate24`（`0x22506d0`）先显示 4 秒提示。第二段在第一、二行分别安排火焰地刺和地刺，为两行各放一株豌豆射手，再分别生成一只普僵。教学以场上敌人数归零作为阶段条件。随后第一行后排换入樱桃裂荚射手，第一、二行各刷 15 只普僵作为第二次对照。清完后调用 `TutorOver`，将常规波次倒计时写为 5 秒。 [第 24 关教学](https://wiki.biligame.com/pvzrh/冒险模式_第24关)
- 火焰地刺的 `JalaSpike.AnimAttack`（`0x2140ba4`）先按无视二类防具的方式结算直接伤害，再通过虚函数调用 `Zombie.SetJalaed`（`0x22e2e88`）。红温附加成功后调用 `Warm`。普通红温在 `Zombie.GetDamage`（`0x22c6378–0x22c63f8`）乘以 1.5，离散伤害结算时向下取整。新的寒冷在 `ColdEffect.OnStart` 移除红温。 `Zombie.Die`（`0x22c9794–0x22c97bc`）对红温目标触发 100 点基础伤害，`JalaedExplode`（`0x22de694`）以 1 Unity 单位为默认碰撞半径，先打伤害，再把状态传给目标。 [红温机制](https://wiki.biligame.com/pvzrh/机制/状态属性)
- `SuperDriverZombie.PositionUpdate`（`0x229a6e4`）读取同行冰道左缘并与车体子物件横坐标比较。未到达冰面时取 0.2 Unity 单位/秒，进入冰面后取继承的车辆速度 0.8 Unity 单位/秒，约为每秒 0.148、0.593 格。它沿已有冰道行驶。 `KillByCaltrop`（`0x229a830`）以 50% 本体韧性为分界，高于分界时先受本体上限一半的伤害。Lua 以格子与车体位置近似冰面边缘及扎胎碰撞。 [雪橇冰车僵尸](https://wiki.biligame.com/pvzrh/雪橇冰车僵尸)
- Lua 使用第二、五行的自编对照阵形，两段分别为每行 1 只与 6 只普僵。第一段提示等待 4 秒，第二段清场后等待 5 秒再出波。樱桃裂荚射手发射直行和折返樱桃，红温由火焰地刺及带红温的死亡目标传递。Lua 使用格子中心近似爆发碰撞，红温外观与樱桃弹采用项目自绘，常规出怪时序由项目编排。

### 第 25 关敌人池与三叉戟投掷

- 首周目 40 波、四旗。`InitZombieList.AdvantureZombieTypeSpawn` 第 25 关分支（`0x2436460`）登记普僵、路障、铁桶、铁门、机械海豚，再跳到共有后缀 `0x24365dc–0x2436600` 加入雪橇冰车和三叉戟僵尸。`TutorManager.Update` 跳过第 25 关的专项教学。Lua 从空草坪开始，初始阳光 300，出怪时间和行号由项目编排，首通解锁地刺王。 [第 25 关](https://wiki.biligame.com/pvzrh/冒险模式_第25关)
- `DrownZombie.Start`（`0x22637b4`）从整数区间 `[5, 10)` 抽取首投等待秒数。`Update`（`0x22637e4`）只在持戟、未进入濒死状态且未被魅惑时推进计时。`OnTriggerStay2D`（`0x2264230`）允许接触同行非地刺植物时提前请求投掷。`AnimThrow`（`0x2263a68`）切换为普通行动状态，再调用 `Shoot(4)`，普通三叉戟僵尸的这次投掷不重置持戟计时。
- 动画控制器 7045 以速率 1 播放 `throw`（片段 5883），在 0.683333 秒触发 `AnimThrow`，相当于 60 Hz 的第 41 帧。Lua 对应动作停步，离手后继续以每秒约 0.08 格前进。
- `Shoot`（`0x2263b70`）从自身列号减四向左扫描同排。超级伞和绿宝石伞优先，其余候选按扫描顺序。无敌植物、浮空植物、花盆与南瓜外壳不参与锁定，南瓜内的植株可被锁定。`DrownProjectile.SetTarget`（`0x201eb7c`）用 1.5 秒计算飞向目标原位置的抛物线。目标还在场时只检测该株，目标离场后允许命中沿途其他合格植株。无目标时以横向 -10、纵向 +5 Unity 单位/秒抛出。Lua 用格子内的矩形近似各植株的碰撞体。
- `DrownProjectile.OnTriggerEnter2D`（`0x201f254`）在普通投掷中按命中时的本体韧性计算伤害，取 20% 向下取整和 60 中的较大值。普通保护伞无法拦截三叉戟，绿宝石伞和红宝石伞承受四分之一的伤害。`WetEffect` 附加 5 秒潮湿，植物行动速度乘以 0.75，再次命中刷新时长。Lua 使用自绘弹体和湿润标记。高难度末旗增援及特殊大三叉戟留待核查。 [三叉戟僵尸](https://wiki.biligame.com/pvzrh/三叉戟僵尸)

### 第 26 关地刺王提示与敌人池

- 首周目 40 波、四旗，初始阳光 300。`InitZombieList.AdvantureZombieTypeSpawn` 第 26 关分支（`0x2436520`）依次登记编号 0、2、4、16、14，随后经共有后缀（`0x24365dc–0x2436600`）加入编号 18 和 20。对应普僵、路障、铁桶、普通雪橇车、机械海豚、雪橇冰车和三叉戟僵尸。Lua 从空草坪开局，出怪秒数和行号由项目编排。 [第 26 关](https://wiki.biligame.com/pvzrh/冒险模式_第26关)
- `AnimUIOver.Die` 在开场结束时调用 `AnimUIOver.ShowText`（`0x20218dc`）。经典冒险的第 26 关从跳转表进入 `0x20222e0`，读取地刺王升级提示，在 `0x2022708–0x202272c` 调用 `Core.InGameText.ShowText`，传入 10 秒和 `cover=false`。该路径按关次选文案，未检查周目，也未暂停出怪。Lua 用战场底部提示显示，并保留正常战斗输入。 [第 26 关提示](https://wiki.biligame.com/pvzrh/冒险模式_第26关)
- `SpikeRock.KillCar`（`0x21718a0`）针对同排车辆调用扎胎虚方法，默认给地刺王扣 50 韧性。地刺南瓜外壳另有 500 韧性的分摊分支。普通雪橇车会直接爆炸，雪橇冰车由 `SuperDriverZombie.KillByCaltrop`（`0x229a830`）按剩余韧性是否高于上限一半决定半血伤害或引爆。Lua 在第 26 关复用已有的升级和车辆接触结算。 [地刺王](https://wiki.biligame.com/pvzrh/地刺王)

### 第 27 关敌人池与学者僵尸

- 首周目 40 波、四旗，首通解锁海蘑菇。`InitZombieList.AdvantureZombieTypeSpawn` 第 27 关分支（`0x2436604–0x243671c`）依次登记编号 0、2、19、16、14、15、20、18、17。即普僵、路障、海豚骑士、普通雪橇车、机械海豚、学者僵尸、三叉戟僵尸、雪橇冰车和潜水僵尸。入口直达传送带，空草坪开局。Lua 波次使用该敌人池，出怪时间和行号由项目编排。 [冒险传送带](#冒险传送带) · [第 27 关](https://wiki.biligame.com/pvzrh/冒险模式_第27关)
- 学者僵尸本体韧性 720，书本为二类防具，韧性 1100。`ElitePaperZombie.TakeDamage`（`0x2265c80`）在读书状态把传入的伤害类型改为普通伤害。`BodyTakeDamage`（`0x2265c9c`）只在怒吼状态允许扣本体韧性。`Charred`（`0x2265cb4`）在怒吼前走普通爆炸伤害入口。冰豆仍通过 `AddfreezeLevel`（`0x22e2d40`）积累冻结值，书本挡住冰伤附带的寒冷。掉书期间的 `Buttered` 和 `SetFreeze` 直接返回，阻止新的黄油和冻结结算。 [学者僵尸](https://wiki.biligame.com/pvzrh/学者僵尸)
- 书本掉落时，继承的 `PaperZombie.SecondArmorFall`（`0x2288d98`）触发掉书动画并写入状态 5。学者僵尸 prefab 45149 使用控制器 6989，`losePaper` 片段 5608 长度 2 秒，速率为 1。在片段的第 1.916667 秒（60 Hz 第 115 帧），`AngrySound`（`0x2289310`）播放怒吼并将状态改为 6。Lua 遇到原有冻结和黄油时暂停掉书动作，已有寒冷会延缓动作。
- 控制器内 `walk` 和 `walk2` 默认速率为 0.4 和 4，`attack` 和 `attack2` 分别为 2 和 6。两段攻击动画都长 2 秒，在片段第 1.083333 秒调用 `Zombie.PlayEatSound`（`0x22cae2c`），随后调用啃咬结算。Lua 按这两个速率，在接触植物后第 33 帧或第 11 帧结算首口 400 伤害，随后每 60 帧或 20 帧结算一次。怒吼后的行进速度乘以 10。Unity 的状态混合、碰撞边界和已有控制效果的组合待实机对照。 [学者僵尸](https://wiki.biligame.com/pvzrh/学者僵尸)

### 第 28 关开场提示与阳光海蘑菇

- 首周目 10 波、一旗，六行雾夜泳池，初始阳光 150。`InitZombieList.AdvantureZombieTypeSpawn` 第 28 关入口（`0x24356cc`）跳到共有分支（`0x24356f4–0x2435720`），登记普僵与路障僵尸，旗帜僵尸随旗波入场。首通解锁路灯花。 [第 28 关](https://wiki.biligame.com/pvzrh/冒险模式_第28关)
- 开场结束后，`AnimUIOver.ShowText` 从第 28 关分支（`0x20222ec`）读出介绍阳光海蘑菇的文案，沿用 10 秒战场提示，期间允许操作。Lua 同样在开场结束后显示提示，常规波次的出怪秒数与行号由项目编排。 [第 28 关](https://wiki.biligame.com/pvzrh/冒险模式_第28关)
- 阳光海蘑菇由海蘑菇作底座、向日葵作叠种材料。客户端植物枚举名为 `SeaSunShroom=1077`，组件和 Lua 关卡 ID 都是 `SunSeaShroom`。`CreatePlant.CheckMix`（`0x2062984–0x2062a2c`）为这个融合结果掉落两枚普通阳光，各值 25，拾取后到账。配表给出的韧性为 300，直接使用该植物卡片的价格和冷却分别是 25 和 7.5 秒。第 28 关通过向日葵卡叠种，按向日葵卡价扣费。 [阳光海蘑菇](https://wiki.biligame.com/pvzrh/阳光海蘑菇) · [融合配方](https://wiki.biligame.com/pvzrh/海蘑菇/融合配方)
- `SunSeaShroom.Start`（`0x21b7e78`）将首段成长倒计时设为 20 秒，`AttributeEvent`（`0x21b7e9c`）第一次成长后再设 40 秒。未受其他效果影响时，自种下满 60 秒长到第三段。`Fertilize.Upgrade` 在 `0x230bec8–0x230bee0` 将当前成长倒计时缩至最多 0.5 秒，每次只加快当前阶段。Lua 播放已有骨架的两段成长动作。 [阳光海蘑菇](https://wiki.biligame.com/pvzrh/阳光海蘑菇)
- `CreatePlant.SetPlantAttributes`（`0x2060ed8–0x2060ef4`）将初次生产倒计时随机设为 4–7 秒。`Producer.ProducerUpdate`（`0x21b36d4`）在归零时开始 0.5 秒出光延时，同时按 15 秒乘以 0.95–1.05 重新计时。`SunSeaShroom.ProduceSun`（`0x21b7f80`）按出光时所处阶段生成 15、25 或 50 阳光。Lua 保留出光延时，使用世界种子采样。白昼睡眠表现和原版发亮演出待进一步对照。 [阳光海蘑菇](https://wiki.biligame.com/pvzrh/阳光海蘑菇)

### 第 29 关敌人池与玩偶匣开箱

- 首周目 10 波、一旗，雾夜泳池，初始阳光 150。第 29 关分支 `InitZombieList.AdvantureZombieTypeSpawn`（`0x2436720–0x2436790`）登记编号 0、2、24，分别为普僵、路障和玩偶匣僵尸。开场文案分流与专项教学分流均未给第 29 关单设提示。Wiki 的初始植物栏为空，首通奖励是仙人掌。Lua 按空草坪开局，出怪时刻及行号由项目编排。 [第 29 关](https://wiki.biligame.com/pvzrh/冒险模式_第29关)
- 路灯花配表为 25 阳光、15 秒冷却、300 韧性。迷雾照亮与一级光照分开结算，前者使用迷雾查询范围，后者由 `Plantern.GetLight`（`0x21612bc`）为周围九格增减光照。Lua 分别结算两种范围，卡片使用配表冷却。 [路灯花](https://wiki.biligame.com/pvzrh/路灯花) · [迷雾取证](#迷雾的照亮范围和回流)
- `JackboxZombie.PopUpdate`（`0x2275118`）检查盒子、`beforeDying` 和当前速度，速度为零时暂停倒计时。`Zombie.BodyTakeDamage` 在本体韧性低于三分之一时设置 `beforeDying`。倒计时耗尽后，`Pop`（`0x2275280`）触发开箱动画并设置状态 11，该状态下 `GetDamage` 将伤害参数改为零。普通玩偶匣控制器 7097 的 `pop` 片段 6125 以速率 2 播放，在片段第 2.166667 秒触发 `AnimExplode`（`0x2275360`），即常速开箱后约 1.083333 秒（60 Hz 第 65 帧）。小丑王控制器 7096 用同样的动画事件时刻，`SuperJackboxZombie.AnimExplode`（`0x229d968`）爆炸后保留本体并使移速翻倍。Lua 用固定帧推进开箱事件并同步骨架进度，爆炸范围沿用棋盘距离，Unity 动画过渡和边缘碰撞仍待实机对照。 [玩偶匣僵尸](https://wiki.biligame.com/pvzrh/玩偶匣僵尸)

### 第 30 关光照教学与敌人池

APK 首周目为雾夜泳池、20 波两旗，起始阳光 150，首通奖励为锤子。`InitZombieList.AdvantureZombieTypeSpawn`（`0x2436794–0x2436820`）登记编号 0、2、25、5，对应普僵、路障、气球和读报僵尸。Wiki 的初始植物栏为空，并记录首轮有分步光照教学，后续周目跳过。 [第 30 关](https://wiki.biligame.com/pvzrh/冒险模式_第30关)

`TutorManager.Update` 按游戏时间倒计时，在 `0x224e43c` 分派至 `TutorUpdate30`。该方法的跳转表对应以下六步。时间从第一条教学提示开始累加，格子按玩家所见的列、行从 1 开始计数。

| 教学秒数 | 分支地址 | 演示 |
| --- | --- | --- |
| 0 | `0x225102c` | 介绍路灯花在迷雾中的作用。 |
| 4 | `0x2251044` | 介绍光照系统。 |
| 8 | `0x2251078` | 清理第 3 列第 2 行，在原位种路灯花，说明相邻九格的一级光照。 |
| 13 | `0x2251114` | 清理第 2 列第 2 行，在原位种流光仙人掌，说明融合植物受光照强化。 |
| 17 | `0x22511b0` | 在第 5 行第 2、3 列和第 6 行第 3 列种三株路灯花，第 6 行第 2 列种流光仙人掌，第 1 行第 7 列种三叶草。每次种植前先清理对应格。第 2、6 行各生成一只普僵，横坐标均为 9.9 Unity 单位。 |
| 32 | `0x22513fc` | 显示持续 5 秒的收尾提示，同时调用 `TutorOver`（`0x22522cc`）清除 `BoardTag.isTutor`，把常规出怪倒计时设为 5 秒。 |

三株路灯花叠加，给第 6 行的示范流光仙人掌提供三级光照。Lua 在第 1、6 行布置自己的演示，在教学第 32 秒恢复常规出怪倒计时，第 37 秒开始首波。战斗仍使用项目编排的出怪时刻与行号，保留两次旗波。教学倒计时和植株生成规则来自 APK 的 4.1 ARM64 静态分析，提示画面及教学期间的输入行为待实机对照。 [第 30 关教学](https://wiki.biligame.com/pvzrh/冒险模式_第30关#机制)

### 第 31 关开场提示与木锤

- 第 31 关首周目为雾夜泳池、20 波两旗，空草坪开局，初始阳光 150，首通奖励为三叶草。APK 中 `InitZombieList.AdvantureZombieTypeSpawn`（`0x2436824–0x24368cc`）登记编号 0、2、25、5、8，对应普僵、路障、气球、读报和铁门僵尸。 [第 31 关](https://wiki.biligame.com/pvzrh/冒险模式_第31关)
- `AnimUIOver.ShowText` 在 `0x202228c–0x20222a0` 为第 31 关选择木锤提示，随后经 `0x2022074` 设为 10 秒，经 `0x202272c` 显示。`TutorManager.Update` 的同段分流只有第 30、35、42 关的专项教学分支。Lua 首轮使用入场后的 10 秒提示，期间可操作，首波按项目编排在第 22 秒出现。Wiki 另外描述了提示期间暂停出怪，是否有独立的出怪时钟控制仍待实机对照。 [第 31 关教学](https://wiki.biligame.com/pvzrh/冒险模式_第31关#机制)
- 普通木锤预制体的 `fullCD` 为 60 秒。`Hammer.Use`（`0x2397534`）调用 `CrushZombie` 播放动作。控制器 7101 的 `crush` 状态以速率 2 播放，片段 6134 在片段时间第 0.233333 秒触发 `AnimCrush`，即从开砸片段起算约 7 个 60 Hz 逻辑帧。这个时间从动画开始计算，点击到动画切入的过渡由 Unity 控制。 [基本玩法·锤子](https://wiki.biligame.com/pvzrh/基本玩法#锤子)
- `AnimCrush` 以木锤落点为中心调用 `OverlapCircleAll`，普通半径 0.5 Unity 单位，检测对象是僵尸碰撞体。冒险默认对圈内未死亡的目标传入 1,000,000 点 `DamageType.MaxDamage`，由目标单独结算。`BalloonZombie.FirstArmorTakeDamage` 耗尽气球防具时触发掉落，剩余伤害不传给本体。只要圈内命中目标，`0x2397430–0x2397434` 就把冷却计时清零，空砸保持可用。 [基本玩法·锤子](https://wiki.biligame.com/pvzrh/基本玩法#锤子)
- Lua 按固定 60 Hz 排入第 7 帧落锤，按落地时的位置检查目标，命中才开始冷却。第 31 关常规敌人和铁桶僵尸的 `BoxCollider2D` 依照预制体中心、尺寸、根缩放及项目骨架脚底换算成矩形，再与落点圆求交。其余单位沿用原有的距离近似与特殊伤害规则。动画过渡、边缘碰撞和领袖等单位的受锤规则仍待实机对照。

### 第 32 关敌人池与普通飞艇投弹

首周目为六行雾夜泳池，30 波三旗，空草坪开局，150 起始阳光，首通解锁杨桃。`InitZombieList.AdvantureZombieTypeSpawn` 的第 32 关分支（`0x24368d0–0x243695c`，共享尾段 `0x2436d9c–0x2436db8`）登记编号 0、2、26、24、4，对应普僵、路障、飞艇、玩偶匣和铁桶僵尸。Wiki 记录空草坪开局，APK 的开场文案及教学分流均没有第 32 关专项分支。Lua 接入空草坪开场与普通选卡，保留自编波次。 [第 32 关](https://wiki.biligame.com/pvzrh/冒险模式_第32关)

- `KirovAirship.FixedUpdate`（`0x227a018`）在 `existBomb` 有效时检查投弹。未魅惑的飞艇以逻辑根位置为中心，用 1×1 Unity 单位的方框检测同行植物碰撞体，排除镐系目标。确认目标后触发投弹动画，并清除 `existBomb`。构造时已携带炸弹，首次发现目标即可触发投弹。 [飞艇僵尸](https://wiki.biligame.com/pvzrh/飞艇僵尸)
- 基础飞艇预制体 `KirovZombie` 使用控制器 6972。其 `throw` 状态播放片段 5541，基础速率 0.5，另接受速度参数。片段开始调用 `CreateBomb`，在片段时刻 0.916667 秒调用 `ReplaceBomb` 恢复 `existBomb`。速度参数为 1 时，两次回调相距约 1.833333 游戏秒，实际间隔还取决于速度和动画切换。 `CreateBomb`（`0x227a3fc`）从飞艇挂点生成独立炸弹，记录出手行号和是否魅惑。 [飞艇僵尸](https://wiki.biligame.com/pvzrh/飞艇僵尸)
- `KirovBomb.Update`（`0x206cf8c`）累加炸弹自己的存活时间，向下位移按存活时间加速，在时间超过 1 秒时引爆。`KirovBomb` 构造函数（`0x206d83c`）给出 500 伤害和 `DamageType.JackboxExplode`。普通炸弹用 1.5×1.5 Unity 单位的方框查询同排植物，套有南瓜的植物通常由外壳承担伤害。魅惑飞艇的炸弹走敌方僵尸分支。 [飞艇僵尸](https://wiki.biligame.com/pvzrh/飞艇僵尸)
- `OnCrash`（`0x2279ad8`）累计干扰量，基础飞艇阈值为 10。触发后销毁飞艇碰撞体并播放坠落动作。控制器 6972 的 `crash` 片段 5539 在 1 秒触发 `CrashEvent`（`0x227a854`），用 `Entity.axis` 的位置调用 `AoeDamage.MidBomb`（`0x2414370`），传入半径 2、伤害 1000，随后结算死亡。`MidBomb` 转入 `Bomb`（`0x2413e90`），圆形查询后按行号过滤，仅保留同行和邻行内未魅惑、可受该爆炸影响的僵尸。 [飞艇僵尸](https://wiki.biligame.com/pvzrh/飞艇僵尸)

Lua 在检测命中的当帧生成独立炸弹，以固定 60 Hz 模拟。第 61 帧引爆，第 110 帧可以补发。释放时记录阵营和位置，发射者死亡后仍继续下落，最后一枚炸弹结算后才判定清场。第 10 次磁力尖刺干扰会使飞艇失去可选中状态，60 帧后结算坠落。Lua 用棋盘单位和实体中心近似物理查询，以飞艇逻辑位置记录横向落点，并用项目自绘标记表现下落。原版挂点偏移、实际碰撞体边界、动画切换相位和魅惑爆炸的可选模式增伤仍待实机核对。

### 第 33 关敌人池与矿工出土

首周目为六行雾夜泳池，30 波三旗，空草坪开局，起始阳光 150，首通解锁南瓜。`InitZombieList.AdvantureZombieTypeSpawn` 的第 33 关分支（`0x2436960–0x2436a24`，共享尾段 `0x2437284–0x243728c`）登记 0、2、3、24、28、25，对应普僵、路障、撑杆、玩偶匣、矿工和气球僵尸。Lua 使用普通选卡和空草坪开局，自编波次覆盖这六类。 [第 33 关](https://wiki.biligame.com/pvzrh/冒险模式_第33关)

矿工用 `Miner_digging` 和 `Miner_rising` 区分潜行与出土。`MinerUpdate`（`0x2285640`）检查 `Entity.axis` 的横坐标，常规草坪在小于 −5 Unity 单位时调用 `Rise`。平衡草坪分支使用 0.5。`Rise`（`0x2285764`）切换为出土状态，设置动画触发器 `rise`，清除镐，旋转实体朝向，并调用 `AdjustPosition` 对齐逻辑坐标。 [矿工僵尸](https://wiki.biligame.com/pvzrh/矿工僵尸)

提前失去镐走另一条路径。`Magnetshroom.TryAttrackZombie`（`0x214e718–0x214e77c`）以 `BucketType.Pickaxe=3` 转交道具，并清空原持有者的镐引用和特殊装备类型。矿工在 `MinerUpdate` 检测到空引用后进入 `Miner_rising`，设置动画触发器 `surprise`。类内的 `Surprised`（`0x2285ab4`）也会清除镐引用并触发这条动画路径。此路径没有自然出土的转向和位置对齐。

| 进入出土的方式 | 控制器 7040 的状态和动画 | 4.1 静态时序 |
| --- | --- | --- |
| 到达左端 | `landing`，片段 5855，时长约 2.716667 秒，基础播放速率 1.5 | 从归一化时间 0.021095 进入，在 0.857961 开始切换到 `dizzy`，相隔约 1.516 秒。`dizzy` 起始调用 `ChangeStatus`。 |
| 潜行中失镐 | `landing 1`，片段 5854，时长约 2.533333 秒，基础播放速率 1 | 从归一化时间 0.044217 进入，在 0.728218 开始切换到 `walk1`，相隔约 1.733 秒。`walk1` 起始调用 `ChangeStatus`。`landing 1` 自己也在片段时刻 2.483333 秒有该回调。 |

`ChangeStatus`（`0x2285bec`）将非死亡状态改回默认。`dizzy` 播放片段 5851，时长约 3.216667 秒，基础速率 0.8，并乘动画速度参数。参数为 1 时，从进入 `dizzy` 到开始切换到 `walk1` 的计算时长约为 3.393 秒，混合时长 0.25 秒。`Lawnf.InLandStatus`（`0x246530c`）将潜行和正在出土都排除在普通地面弹道目标之外。`MinerZombie.SetFreeze` 和 `SetCold`（`0x228551c`、`0x2285538`）只在潜行拒绝对应控制。

矿工的啃咬片段 5852 时长 2.7 秒，状态播放速率 1.8，并乘动画速度参数。在片段 0.916667 和 2.166667 秒调用两次 `PlayEatSound`。该回调（`0x22cae2c`）校验当前目标并分派伤害，植物路径经 `Zombie.AttackPlant` 读取矿工的啃咬伤害 50。Lua 在常速啃咬的第 31、73 逻辑帧扣除两次伤害。寒冷减慢啃咬，冻结暂停计时。

`MinerZombie.OnTriggerStay2D`（`0x2285898`）只在潜行期间检查同行植物。究极黑曜石土豆坚果、多功能南瓜和矿工南瓜直接触发 `Surprised`。究极激光南瓜和究极磁爆南瓜会查询磁力组，组内有多功能南瓜或矿工南瓜才触发。该路径保留镐的外观，和磁力菇吸取镐不同。Lua 已接入三种直接阻挡，两个究极南瓜的连锁触发仍待接入。 [矿工僵尸](https://wiki.biligame.com/pvzrh/矿工僵尸)

Lua 以 60 Hz 结算，自然出土 91 帧后进入晕眩，常速晕眩 204 帧后可恢复移动和啃咬。失镐或被阻挡时，104 帧后恢复左行。矿工出土和晕眩期间留在原地，晕眩期间成为地面目标。起身位置使用 Lua 棋盘的左侧边界，碰撞边缘、动作混合和实际首个可啃咬帧仍待 MuMu 实机对照。

### 第 34 关敌人池与白鲸骑士跳跃

APK 首周目为六行雾夜泳池，40 波四旗，空草坪开局，起始阳光 150，首通解锁磁力菇。`InitZombieList.AdvantureZombieTypeSpawn` 的第 34 关分支（`0x2436a28–0x2436aec`，共享尾段 `0x2437284–0x243728c`）加入 0、2、24、27、25、28，对应普僵、路障、玩偶匣、白鲸骑士、气球、矿工。Lua 使用空草坪开局与普通选卡，自编波次覆盖这六类。 [第 34 关](https://wiki.biligame.com/pvzrh/冒险模式_第34关)

`DolphinriderZ.FixedUpdate`（`0x225e694`）在冲刺状态、未魅惑且没有冻结效果时做跳跃检测。矩形中心相对 `Entity.axis` 为横向 −0.4、纵向 +1 Unity 单位，构造函数（`0x225ef28`）设宽 0.7、高 2。查询到同行有效植物才设为跳跃状态并触发 `jump`。缠绕水草类和带排除标记的植物跳过。基础类会写入高坚果阻挡的失败标记，但白鲸的 `JumpFail`（`0x2292a08`）为空，高坚果因此不打断其跳跃。 [白鲸骑士](https://wiki.biligame.com/pvzrh/白鲸骑士)

白鲸使用控制器 7043 和跳跃片段 5859，基础速率为 1，该状态无速度参数。片段在 0.733333 秒调用 `JumpFail`，1.25 秒调用 `CreateWaterSplash`，1.916667 秒调用 `JumpOver`。控制器从归一化时间 0.869565 开始向游泳状态混合，混合时长 0.25 秒。`SnowDolphinrider.JumpOver`（`0x2292960`）先恢复普通状态，再绕 Y 轴旋转 π，沿用当时的 `axis` 位置调用 `AdjustPosition`，最后写入右向。`Lawnf.InLandStatus`（`0x246530c`）把跳跃状态排除在普通地面弹道目标之外。 [白鲸骑士](https://wiki.biligame.com/pvzrh/白鲸骑士)

仓库骨架的跳跃根节点横移曲线首尾相差约 −4.164 个动画单位，接近 3.08 格的名义横移。Lua 把横移分段推进，第 75 逻辑帧在当前位置发出水花，第 115 帧掉头，之后开始向右游泳。起跳检测用同行植物中心和近似接触半宽，落点限在棋盘左侧边界。原版刚体位移受根运动与状态混合共同影响，实际轨迹、碰撞边缘和动画切换待实机对照。

折返后的 `eat` 片段 5862 基础速率 1.5，另乘速度参数，在片段 1.25、2.916667 秒调用两次 `PlayEatSound`。Lua 在常速啃咬的第 50、117 帧各结算 50 伤害。寒冷减慢啃咬，冻结暂停计时。

### 第 35 关磁力教学与小丑王亡语

APK 首周目为六行雾夜泳池，40 波四旗，空草坪开局，起始阳光 150，首通解锁猫尾草。`InitZombieList.AdvantureZombieTypeSpawn` 的第 35 关分支（`0x2436af0–0x2436bb4`，共享尾段 `0x2436d9c–0x2436db8`）登记 26、0、2、8、30、106、4，对应飞艇、普僵、路障、铁门、小丑王、铁桶坚果僵尸和铁桶僵尸。Wiki 记载首周目进行分步教学，已进入后续周目时跳过。Lua 从空草坪开始，使用自编格位分步摆出演示植物。 [第 35 关](https://wiki.biligame.com/pvzrh/冒险模式_第35关#机制)

`TutorManager.Update`（`0x224e294`）按游戏时间倒计时，关次 35 分派到 `TutorUpdate35`（`0x2251448`）。跳转表与共享计时写回（`0x22519e0–0x22519e4`）给出以下流程。时间从第一条提示开始累计。

| 教学秒数 | 分支地址 | 演示 |
| --- | --- | --- |
| 0 | `0x22514f0` | 介绍磁力系统，持续 5 秒。 |
| 5 | `0x225152c` | 生成一对相邻磁力菇和一株三叶草，演示八方向相邻的磁力植物连线。 |
| 17 | `0x225163c` | 在水路追加两株海磁力菇，演示连线可跨多株植物。 |
| 29 | `0x2251704` | 加入两株磁性杨桃，演示只要中间链路连通就属于同组。 |
| 41 | `0x22517ec` | 新增磁力仙人掌、磁力菇和三叶草，演示位置分开的磁力组。 |
| 47 | `0x22518fc` | 在原先两组之间追加两株海磁力菇，演示如何接通。 |
| 53 | `0x22519f8` | 提示磁力组能够强化部分植物，调用 `TutorOver`（`0x22522cc`）释放出怪倒计时并设为 5 秒。 |

首波因此在教程开始约 58 秒后进入常规流程。演示使用 `CreatePlant.SetPlant` 布置植物，数步先经 `TutorManager.ClearPlant` 清理指定格。脚本特别在第 5、41 秒放置三叶草，Wiki 对配组的说明省略了这两次清雾。Lua 教学期间允许操作和推进战斗计时，常规波次从第 58 秒开始。后续周目跳过演示。原版的提示覆盖层和输入行为仍待实机对照。 [第 35 关教学](https://wiki.biligame.com/pvzrh/冒险模式_第35关#机制)

小丑王的自然开箱见第 29 关取证。`SuperJackboxZombie.DieEvent`（`0x229dac0`）只在死亡理由为 0 且仍持有盒子时走亡语分支。它从 0 到初始倒计时均匀抽样，抽值大于当前剩余时间才执行原地爆炸并生成同阵营的普通玩偶匣，概率随已流逝时间线性增加。生成后覆盖子体的剩余倒计时，从 4.40–7.54 秒重新抽取（`0x229dc48–0x229dc94`）。`Mower.AttackZombie`（`0x20b09e8`）调用死亡逻辑时传入理由 1。Lua 将扣减血池致死视作普通死亡，割草机、吞噬、溺亡和直接灰化等路径跳过亡语。抽样由同局随机种子驱动，子体重新抽取 4.40–7.54 秒。

### 第 36 关雾夜传送带与铁桶坚果气球

首周目为六行十列雾夜泳池，40 波四旗，首通解锁卷心菜投手。空草坪开局，直接进入传送带。第 36 关专项教学在 `TutorManager.Update` 分流（`0x224e348–0x224e364`）落到默认返回。Lua 略过专项提示并进入传送带，波次时间与出怪行号由项目编排。 [第 36 关](https://wiki.biligame.com/pvzrh/冒险模式_第36关)

- `InitZombieList.AdvantureZombieTypeSpawn` 的跳转表（`0xcbe7ec`）将第 36 关分派到 `0x2436bb8–0x2436cec`，末尾共用 `0x2437284–0x243728c`。依次登记枚举 0、2、24、27、25、4、28、29、30、26，对应普僵、路障、玩偶匣、白鲸骑士、气球、铁桶、矿工、铁桶坚果气球、小丑王、飞艇。Lua 编队覆盖这十类，旗帜僵尸随旗波入场。
- 首帧发卡，此后每 4 秒补一张，满 13 张停表。4.1 的 11 个抽选位置中，杨桃和路灯花各两项，寒冰菇和其余六种植物各一项。带上已有同种卡时还会按数量重抽。Lua 场景回归已覆盖零阳光入场、正常发出的卡融合磁力三叶草、通关、奖励和读档。 [卡池和重抽取证](#冒险传送带)
- 铁桶坚果气球的配表为本体 270、空中一类防具 500。`IronBalloonZombie.FirstArmorTakeDamage`（`0x2273828–0x2273880`）在飞行状态消耗防具，归零时转入 `Fall`，该次伤害的溢出部分不扣本体。在水面上方坠落调用 `Die(2)`（`0x22773944–0x22773968`）。陆路坠落立刻将一类防具当前值和最大值设为 2200（`0x2277396c–0x2277398c`）。`Board.GetBoxType`（`0x208f784`）将行列夹在棋盘内，再读该格地形。Lua 使用同一落点判定，空中韧性仍按初始倍率计算，落地防具固定为 2200。
- `IronBalloonZombie.FirstArmorBroken`（`0x22773a0c–0x22773ae0`）只在落地状态更新防具外观。当剩余一类防具严格低于最大值的三分之二和三分之一时切换对应破损图。初始 2200 防具分别在剩余 1466、733 时首次越过阈值。陆路换甲同时对 Animator 发出 `fall` 触发（`0x22773994–0x227739ac`）。Lua 从换甲时点播放项目现有的 63 帧坠落片段，动作期间按地面状态结算，水中死亡直接使用死亡动作。破损贴图切换仍待对照。 [铁桶坚果气球僵尸](https://wiki.biligame.com/pvzrh/铁桶坚果气球僵尸)

### 普通扶梯的架设、回收和修补

`LadderZombie.OnTriggerStay2D`（`0x227bfe8`）和 `OnTriggerEnter2D`（`0x227c12c`）等待持梯、未魅惑且尚未进入掉头阶段的扶梯僵尸接触同行植物。目标格需没有梯子，目标采用 `TypeMgr.GetPlantTag`（`0x249d198`）写入的坚果标签。坚果基础类、高坚果类和南瓜类属于候选，`TypeMgr.BigNut`（`0x249db68`）判定的大坚果类排除在外。动画 `set`（pathId 5938）在 0.5 秒触发 `AnimSetLadder`（`0x227c280`），这时才在目标格生成梯子并清空僵尸的二类护甲。Lua 从接触开始计时，保持现有的棋盘碰撞范围。 [扶梯僵尸](https://wiki.biligame.com/pvzrh/扶梯僵尸)

`Plant.Die` 在 `0x20da468–0x20da4b0` 查询并移除本格扶梯。Lua 移除同格任意一层植物时也会清梯，融合替换则经由移除旧植株触发。

`Zombie.CanAttack` 在 `0x22e0f04–0x22e0f1c` 调用 `GetLadder`，梯子生效时跳过对该格植物的啃咬。`GetLadder`（`0x22e12c8`）按列、行记录上次触发位置，开始计时后持续 1 秒。计时期间接触另一架梯子不会重置，结束后也不会在原格重复触发。`Zombie.OnAnimatorMove`（`0x22dc7e4–0x22dc830`）每帧将 `deltaTime` 从横向根运动量中扣除，`OnFixedUpdate`（`0x22dcd90–0x22dcdc8`）将累计位移施加到刚体。完整计时额外向左移动 1 Unity 单位，即约 0.741 格。扶梯加成沿水平方向施加，地面子弹仍能命中。

Lua 按棋盘接触范围触发加速，以已有步态表现位移。标准体型和小鬼可以通行，巨型僵尸继续受该格阻挡。`Gargantuar.GetLadder`（`0x226bf28`）固定返回假。拆掉扶梯不会中途清空计时。原版代码在 `OnAnimatorMove` 中只因击飞效果跳过这段根运动。Lua 让已启动的扶梯位移在冻结和黄油期间继续推进，普通步行与啃咬照常受控。这两种控制叠加的结论来自静态分析与 Lua 回归，待实机复测。 [扶梯僵尸](https://wiki.biligame.com/pvzrh/扶梯僵尸) · [Unity 动画位移回调](https://docs.unity.com/en-us/engine/6000.6/script-reference/unityengine/monobehaviour/onanimatormove)

`Magnetshroom.TryAttrackZombie` 在 `0x214e4a4–0x214e4e4` 对手持的普通扶梯写入 `BucketType.Ladder=7`，调用 `LoseLadder` 并转交装备。`SearchZombieWithIron` 在 `0x214e164–0x214e1e4` 移除已架设的普通扶梯并复制道具，红梯在此前的 `0x214e0bc–0x214e0c0` 被排除。两条普通扶梯路径均可拾取，磁力菇消化后销毁，磁力三叶草消化后释放到场上。Lua 复用现有的铁器拾取和过期计时，红梯行为待单独核对。 [扶梯](https://wiki.biligame.com/pvzrh/扶梯)

`Bucket.Recipes` 中没有普通扶梯配方。`Plant.UseItem` 在 `0x20df8f0–0x20df970` 进入通用修补分支，对铁桶坚果、铁桶南瓜等符合条件的植物回复 500 韧性，铁桶道具才会对这两种植物回复最大韧性的 50%。Lua 的拾取操作沿用项目已有的点击交互，点到不可修补的植物时保留手中的扶梯。

### 铁门防具、火焰溅射与磁吸

普通铁门僵尸的本体为 270 韧性，铁门提供 1100 二类防具韧性。`DoorZombie.SecondArmorFall`（`0x225f724`）在铁门被打碎时移除门及握门部件。静态分析与拾取回归均把破碎和磁吸视为两条路径，只有磁吸会产生可用铁门。Lua 使用现有铁门贴图和卸门步态。防具的裂纹阶段与吸附动画仍待核对。 [铁门](https://wiki.biligame.com/pvzrh/铁门) · [铁门僵尸](https://wiki.biligame.com/pvzrh/铁门僵尸)

`Bullet.FireZombie`（`0x26b1344`）先结算直击并解除冻结、寒冷，再由 `AllowSputter`（`0x26b14f0`）按剩余防具判断是否进入溅射。铁门被同一发打碎时可以溅射，背面直击绕过仍完好的铁门时依然阻止溅射。`FireOtherZombie`（`0x26b1628`）检查约 100 像素距离内的目标。普通火焰豌豆在 `0x26b194c–0x26b19a8` 用直击伤害除以合格目标数，整数商至少为 1，并受直击伤害的 33% 上限约束，最终向下取整。直击为 40 时，一名合格的附近目标受 13 点溅射，四名时每名受 10 点。Lua 以项目棋盘的 100/135 格距离检测，其他二类防具的溅射筛选及其朝向判定仍待逐项复核。 [黄色火焰豌豆](https://wiki.biligame.com/pvzrh/黄色火焰豌豆子弹)

`Magnetshroom.TryAttrackZombie` 在 `0x214e314–0x214e3b0` 清空铁门的二类防具池，将门转交为 `BucketType.Door=10`，并调用 `DestoryHand` 切换失门状态。兼有铁桶和铁门的铁桶豌豆铁门僵尸先失去铁桶，再失去铁门。磁力菇可供玩家拾取，磁力三叶草也可把铁门释放到场上。`Bucket.Recipes` 无铁门配方，`Plant.UseItem` 的通用修补分支给符合条件的植物回复 500 韧性。 [铁门](https://wiki.biligame.com/pvzrh/铁门)

### 投篮车的锁定、飞行与落点

`CatapultZombie` 构造函数在 `0x225b540–0x225b544` 写入 25 发。`CataUpdate`（`0x225b0d8`）检查剩余弹量、载具位置和魅惑状态。`SearchPlantUpdate` 在 `0x225b2c4–0x225b354` 选取同路且在车前、水平距离最远的植物，跳过浮空、地刺类及由 `TypeMgr.IsPickaxeStar` 判定的植物。同一距离保留最先遍历到的候选。有可用候选时，仅在 `_target` 为空时写入新目标（`0x225b3bc–0x225b3f0`）。`AnimShoot` 成功发射后清空 `_target`。Lua 保留基准 3.4 秒发射间隔，以屋顶网格坐标近似允许投篮的区间。 [投篮车僵尸](https://wiki.biligame.com/pvzrh/投篮车僵尸)

普通投篮的 `0x225a6dc–0x225a75c` 扣除一发弹药、设置 60 伤害，并向 `Bullet.ThrowTo(Plant, …)` 传入 2 秒飞行时间。爆破型的 `0x225b6f0–0x225b710` 在剩余弹量大于 20 时发篮球，之后改发 `Bullet_superCherry`，依旧传入 2 秒（`0x225b7b0–0x225b7d8`）。`Bullet.ThrowTo`（`0x26b0dcc`）读取发射时的目标位置，并调用 `SetSpeed` 解算抛物线。Lua 固定落点，允许到达时击中该格补种的植物。爆炸樱桃可以在空地引爆，见 `Bullet_superCherry.HitLand`（`0x20450d4`）。爆炸对普通植物的 1000 伤害由 `BombCherry` 初始化（`0x206c8a8`）。Lua 以十字相邻格和当前斜坡投影模拟命中，Unity 碰撞体与动画的首发帧仍待实测。 [爆破投篮车](https://wiki.biligame.com/pvzrh/爆破投篮车僵尸)

抛射物碰到植物时，`Bullet.Blocked` 在 `0x26afbac–0x26afbc0` 查询目标格附近的三乘三格。叶子保护伞拦下篮球后无自损，拦下 `Bullet_superCherry` 时在 `0x21a2280–0x21a22c8` 承受 100 伤害。两个投篮车型号均被 `Bullet.AllowSputter` 排除，普通型的 31 号在 `0x26b1598–0x26b15b8` 的掩码内，爆破型的 112 号在 `0x26b1560–0x26b1564` 被排除。火焰豌豆直击仍结算，溅射不会由投篮车触发或伤到它。 [叶子保护伞](https://wiki.biligame.com/pvzrh/叶子保护伞)

### 普通蹦极的标靶、拦截与抓取

`BungiZombie.Stealable`（`0x22597cc`）排除浮空和双格植物，以及载着植物的花盆。睡莲在同格仍有地面植物时也被排除。冒险使用 `SetTarget`（`0x2258854`）扫描全场可抓取植物，若普通向日葵和双子向日葵合计只有一株，则从候选中剔除这一株（`0x2258adc–0x2258bb0`）。随后随机抽取一株，仅保存横纵坐标和格号。Lua 在无候选时让蹦极立即离场。IZ 分支（`0x2258954–0x22589a8`）使用指定落点。 [蹦极僵尸](https://wiki.biligame.com/pvzrh/蹦极僵尸)

普通蹦极以每秒 10.8 Unity 单位下降，数值来自构造函数中的 12 和 `PositionUpdate`（`0x2259c58–0x2259c74`）使用的 0.9 倍率。下降到离地 2 单位以内时开始按标靶格查询三乘三范围内的保护伞，约到离地 0.5 单位时再查一次，随后切入抓取动画（`0x2259d30–0x2259db0`）。APK 普通蹦极的 `attack` 动画（pathId 5846）在约 0.683333 秒触发 `AnimCatch`。Lua 以 60 Hz 对应该动画的第 41 帧，并将保护伞拦截窗口放在动画开始前约 0.139 秒。标靶到抓取仍用 6–8 秒的采样总时长，升空撤离结算为离场。 [叶子保护伞](https://wiki.biligame.com/pvzrh/叶子保护伞)

`AnimCatch` 在 `0x225a270–0x225a324` 重新查询标靶的一格植物，按 `Stealable` 过滤后随机抓取一株。该格补种的植物可被带走，移走的植物留在新格。命中内层时保留同格南瓜和花盆。魅惑标志在 `0x225a1ec–0x225a1f0` 令抓取跳过选株。IZ 使用的 `BySteal` 死亡原因在 `Plant.Die` 的 `0x20da448–0x20da464` 仍可触发阳光掉落。

### 瓜跳蓄力、轨迹与保护伞击退

`SuperPogoZombie.Update`（`0x22a0014`）在可跳区间内停住刚体，按实际帧时间累计蓄力至 5 秒。`0x22a0180–0x22a01ac` 触发大跳动画并写入初速。APK 的 `jump2` 动画（pathId 5959）在第 0 帧触发 `BigJump`，切换为 `Polo_bigJump`。Lua 以棋盘第 5 列中心至末列中心左侧 10.5/135 格作为蓄力区间，暂按普通冒险的 5 秒处理。 [瓜跳僵尸](https://wiki.biligame.com/pvzrh/瓜跳僵尸)

`0x22a019c–0x22a01ac` 写入的速度向量为每秒向左 4.25 Unity 单位、向上 6 Unity 单位。重力系数为 10，来源为 `Zombie` 构造函数的 `0x22ca078–0x22ca07c`。`PositionUpdate`（`0x22a022c`）逐帧施加速度，并在下落时调用 `Mouse.GetLandY` 查询高度。平地理想轨迹约 1.2 秒、横移 5.1 Unity 单位，即约 3.78 格。Lua 用 60 Hz 维护飞行状态，以 `Mouse.GetLandY` 的 0.22 斜率近似屋顶落点，再映射到项目网格。4.1 的理想距离与 Wiki 机制栏的约 320 像素有出入，精确落地帧、屋顶起点高度和空中弹道碰撞仍待实机核对。 [瓜跳僵尸](https://wiki.biligame.com/pvzrh/瓜跳僵尸)

基础 `Umbrellaleaf` 的拦截入口为投掷物 `Block` 和蹦极 `BlockBungi`。黄油保护伞的 `CornUmbrella.OnTriggerStay2D`（`0x212477c`）由同行接触触发，设 1 秒冷却。`BlockZombies`（`0x2124a44`）查询 2 Unity 单位半径内的同行僵尸，排除载具，并对普通跳跳和瓜跳调用 `LoseJumper`。`Plant.SearchUniqueZombie`（`0x20ddc90`）的状态筛选排除大跳腾空状态。Lua 用本格近似触发范围。基础击退为 2 Unity 单位及 40 伤害，保护伞花盆把击退改为 3 Unity 单位。一次击退 1 只、2–4 只、5 只及以上时，伞分别扣 100、150、250 韧性。 [黄油保护伞](https://wiki.biligame.com/pvzrh/黄油保护伞) · [叶子保护伞](https://wiki.biligame.com/pvzrh/叶子保护伞)

`SuperPogoZombie.LoseJumper`（`0x22a0674`）沿用独立的一类防具池，断杆时终止空中速度并校正落脚点。Lua 的磁吸断杆在当前横坐标落地，黄油保护伞击退也保留西瓜防具剩余韧性。

## 西瓜预判投掷与溅射

以下地址为 4.1 APK 的 ARM64 `libil2cpp.so` RVA。草坪格的换算沿用横向 135 像素即 1.35 Unity 单位。

| 方法 | 4.1 执行分支 |
| --- | --- |
| `Thrower..ctor` `0x223069c`、`Thrower.Shoot1` `0x222fdf0` | 标准飞行时间 1.5 秒。开火时把该时长和当前目标传给 `Bullet.ThrowTo`。 |
| `Bullet.ThrowTo` `0x26b0a30`、`Lawnf.CalculateProjectileWithSpeed` `0x26c7fcc` | 发射点距离目标碰撞体中心小于 1.5 Unity 单位时，飞行时间改为 0.1 秒。读取目标碰撞体位置和当前速度，预判落点。使用工程重力的 1.5 倍。`globalgamemanagers` 的 `Physics2DSettings.m_Gravity.y` 为 −9.81，弹道的竖向加速度约为 −14.715 Unity 单位/秒²。 |
| `Bullet_melon.HitZombie` `0x203428c`、`HitLand` `0x20337b0` | 直击生成一次西瓜破碎粒子，按 `NormalAll` 结算 80 点，再溅射。落地也生成一次破碎粒子并调用溅射，主目标为空。 |
| `Bullet_melon.AttackOtherZombie` `0x20338c4`、`0x20339d0` | 以弹体当前位置下移 0.5 Unity 单位后为圆心查询半径 1.5，最多收集 50 个碰撞体。伤害分母取查询返回数。受击者另行筛选，排除主目标、魅惑者、隔两行及以上的僵尸，以及掘地、起跳、飞行和蹦极等状态。 |
| `AttackOtherZombie` `0x2033b84–0x2033bc8`、`PotEffects.MelonPotEffect` `0x246dd24` | 普通西瓜溅射取 `min(floor(伤害 × 0.33), max(1, floor(8 × 伤害 / 查询数)))`。例如伤害 80 时上限 26，查询 27 个碰撞体时为 23。西瓜花盆在开火时赋予强化标记，伤害取 `floor(伤害 × 0.67)`，80 点直击对应 53 点溅射。 |

Lua 按 60 Hz 推进抛物线，使用草坪坐标估算命中和溅射范围。护甲和伤害在模拟落点结算，西瓜花盆状态在开火时记录。原版碰撞体边缘、屋顶斜坡上的提前命中时刻，以及落地前落点偏移仍待实机测量。 [西瓜子弹](https://wiki.biligame.com/pvzrh/西瓜子弹) · [西瓜花盆](https://wiki.biligame.com/pvzrh/西瓜花盆)

## 玉米加农炮的装填、发射与灰烬伤害

| 4.1 APK 入口 | 行为 |
| --- | --- |
| `CobCannonPrefab` 34360 的组件 209385、数据资产 195517、`CreatePlant.SetPlant` `0x205fbcc–0x205fbf8` | 普通预制体的 `firstLoad` 和 `avaliable` 初值均为 0，攻击间隔初值为 36 秒。冒险融合经 `CreatePlant.CheckMix` 创建新植株，`SetPlant` 将配置中的 35 秒写入实例。 |
| `CobCannon.Start` `0x2123884`、`StartShoot` `0x21238e4` | `Start` 读取实例上的 35 秒启动首次装填，确认发射时重置同样的倒计时。计入推弹后，无施肥时约在 36.08 秒可瞄准。 |
| `CobCannon.AttributeEvent` `0x212394c`、控制器 6482 的 `charge` 片段 4189、`Shoop` `0x2123b64` | 倒计时结束后以 1.2 倍速推弹。片段 1.3 秒的事件开放瞄准，换算为实际 65 帧。约第 75 帧开始切到待发动作。 |
| 控制器 6482 的 `shooting` 片段 4192、`CobCannon.AnimShoot` `0x21239a0` | 射击从待发状态进入，片段第 77 帧播放炮声，第 104 帧生成炮弹，第 135 帧开始回到待机。离膛前移除炮身会取消发射。 |
| `Fertilize.Upgrade` `0x230bdf0` 和 `0x230bec8–0x230bee0` | 普通肥料把正值属性倒计时压到最多 0.5 秒。之后仍须经过推弹动画事件才可瞄准。 |

Lua 的冒险手动炮在入膛事件后接受瞄准，确认过早时等入膛状态退出再开始射击。发射特效与离膛一起触发。

| 4.1 APK 入口 | 炮弹运动和命中 |
| --- | --- |
| `Mouse.LeftClickWithSomeThing` 的 `0x2326338–0x2326378`、`CobCannon.AnimShoot` 的 `0x2123a50–0x2123aa4` | 将鼠标位置转换为世界坐标并保存。发射时从这个点计算炮弹的判定行，同时保留落点的连续横纵坐标。 |
| `MoveWay_cannon.PositionUpdate` `0x204e870` → `Bullet.CannonBulletUpdate` `0x26b1fb4` | 炮弹在炮口上方垂直升空。固定更新在一秒内保持向上速度为行数的两倍，到时换到瞄准点正上方并保持当前高度，随后以行数的三倍速度垂直下降。五行屋顶对应上升 10、下降 15 Unity 单位/秒。 |
| `Bullet.HitLandUpdate` 的 `0x26af3a8–0x26af400`、炮弹预制体 69117 | 只在下降时查询炮尖，炮尖越过点击点的高度才结算爆炸。炮尖相对弹体中心的偏移按预制体缩放换算约为 1.09 Unity 单位。屋顶投影改变落点高度，因此会改变下落时长。 |

Lua 保留草坪内的格内点击坐标，兼容只带行列的旧命令。炮弹按 60 Hz 逻辑运动，换到目标列时在屏幕坐标中保持高度，爆炸特效回到点击点。炮口高度和僵尸碰撞体沿用项目的近似坐标，原版动画过渡及场外瞄准尚待实机核对。 [炮弹弹道分类](https://wiki.biligame.com/pvzrh/机制/子弹与特效)

普通玉米加农炮在 `CobCannon.AnimShoot`（`0x21239a0`）生成类型 65 的炮弹。`Bullet_cannon.HitLand` 在 `0x26b8ea4–0x26b8eb8` 从落点以 2 Unity 单位为半径查询碰撞体，约合 200 像素或 1.48 格。类型 65 的分支在 `0x26b9324–0x26b9388` 跳过魅惑僵尸及相隔两行以上的目标，对其余命中目标调用 `Zombie.Charred`，传入炮弹伤害及类型 `Carred`。

`Zombie.Charred` 在 `0x22dd354–0x22dd368` 读取难度与本体韧性。难度低于 4 时，本体韧性不高于炮弹伤害即直接灰化，护甲不计入阈值。本体韧性高于阈值时进入普通伤害结算。Lua 的冒险手动炮按 1800 伤害和上述阈值处理，以僵尸的草坪坐标近似碰撞体。 [玉米加农炮](https://wiki.biligame.com/pvzrh/玉米加农炮) · [玉米加农炮炮弹](https://wiki.biligame.com/pvzrh/玉米加农炮炮弹)

## 巨人投掷与小鬼着地

| 4.1 APK 入口 | 行为 |
| --- | --- |
| `Gargantuar.BodyTakeDamage` `0x226a800`，`0x226aa6c–0x226aae4` | 受伤后生命低于一半、状态为 `Gargantuar_withImp`、Unity 横坐标大于 3、未被魅惑且未启用塔防标记时触发投掷并消耗携带状态。首列左边界为 −5.6，每格宽 1.35，因此投掷边界距首列左缘约 6.370 格。Lua 把边界映射到复刻的棋盘坐标。 |
| `Gargantuar.AnimThrow` `0x226b070`、动画控制器 6943 的 `throw` clip 5424 | 动作在 2.25 秒触发离手，持续 170/60 秒。若中途死亡或被魅惑，动画回调跳过生成。原版查找 `Shoot` 挂点的横坐标。普通巨人预制体 70054 的局部横坐标是 −8.15，根比例为 0.38，因此常规巨人的小鬼在前方 3.097 Unity 单位生成。原版同时移除巨人预制体的第 6 至 20 号子节点，Lua 隐藏对应的小鬼与白绳部件。 |
| `ImpZombie.Thrown` `0x226b344`、`Awake` `0x2272a04`、`Start` `0x2272acc`、`PositionUpdate` `0x2273068` | 抬高 1.5 Unity 单位，进入 `Imp_fly`。同一行投掷时初始竖向速度为 1 单位/秒，逐帧扣减 4.5 单位/秒²。横向速度默认向左 3 单位/秒，起抛点在第 6 列及其左侧时为 2 单位/秒。下降到 `Mouse.GetLandY` 后进入着地动作。 |
| `Lawnf.InLandStatus` `0x246530c`、`ImpZombie.StartLand` `0x2272e1c`、`Land` `0x2272934` | `Imp_fly` 排除在普通地面弹道外，`Imp_Land` 可被命中。着地时以向左 1.5 单位/秒趔趄，`land` clip 5491 在 20/60 秒恢复默认状态并清空刚体速度。腾空或趔趄期间冻结改为寒冷、黄油控制跳过。 |

Lua 沿用已有的巨人和小鬼动画，在屋顶按 60 Hz 推进高度和横向速度。屋顶接触帧、受控动画的转换时点和保护伞大招对空中小鬼的交互仍待实机对比。 [巨人僵尸](https://wiki.biligame.com/pvzrh/巨人僵尸) · [小鬼僵尸](https://wiki.biligame.com/pvzrh/小鬼僵尸)

## 巨人砸击

| 4.1 APK 入口 | 行为 |
| --- | --- |
| `Gargantuar.OnFixedUpdate` `0x226ad74`、`GetCols` `0x226bf30` | 在面向一侧、离自身 1 Unity 单位处，以宽 1.3、高 2 的矩形查询碰撞体。找到同路可攻击植物或对立僵尸后触发砸击。Lua 用同行、前方约 200 像素即 1.48 格的范围近似实体碰撞框。 |
| 动画控制器 6943 的 `attack` clip 5421、`Gargantuar.AnimCrash` `0x226b3d0` | 循环时长 170/60 秒，落锤事件在 110/60 秒。事件重新查询碰撞，累积受击植物的列，再遍历各受击格。对同路的对立僵尸按 1800 点 `Shieldless` 伤害处理，绕过二类护甲。控制器可在第 155 帧转为行走或投掷。Lua 在退出点处理排队的投掷及目标消失，仍有目标时衔接下一锤。 |
| `Gargantuar.Crashable` `0x226bc28`、`CrashPlant` `0x226bd88` | 普通植物走压碎分支，可命中同一格的多层。抗压标签、黑曜石坚果等走 `500 × 僵尸等级` 的伤害分支。遇到格内抗压植物时会过滤睡莲。Lua 普通巨人按基础等级结算 500 点。 |
| `SpikeRock.Crashed` `0x2171ae0` → `Caltrop.Crashed` `0x211ce44` → `Plant.Crashed` `0x20dbbd8` | 地刺王等指定类型由 `0x20dc074` 的 50 点伤害分支结算。地刺南瓜另有 `TryProtectByCaltropPumpkin` `0x20db8f4` 与 `CaltropPumpkin.Crashed` `0x211e228`，可为指定地刺类分摊碾压，每次扣 500 韧性。 |

Lua 让冻结和黄油暂停动作，让寒冷减缓动作。骨架播放和伤害结算共用动作进度，落锤时按当前场上的层叠关系逐层结算。原版的碰撞边缘、特殊植物的护持和压扁后的演出仍待实机比对。 [巨人僵尸](https://wiki.biligame.com/pvzrh/巨人僵尸) · [地刺南瓜](https://wiki.biligame.com/pvzrh/地刺南瓜)

## 机械巨人的头颅与接触碾压

| 4.1 APK 入口 | 行为 |
| --- | --- |
| `IronGargantuar.BodyTakeDamage` `0x2274348`、`LoseIronHead` `0x227405c` | 基础本体韧性 3000。受伤至三分之二时显示受损头、身体、手臂和脚。严格低于三分之一时解除机械头颅的可吸取状态，保留当前韧性。损伤外观来自预制体 62767 前四个节点下的受损部件。 |
| `Magnetshroom.TryAttrackZombie` `0x214e1f4`，摘头分支 `0x214e58c–0x214e5bc` | 把剩余的本体韧性限制在最大本体韧性的三分之一，向下取整，再调用 `LoseIronHead`。普通磁力菇吸取后进入 15 秒消化。 |
| `Bullet.AllowSputter` `0x26b14f0` | 机械巨人类型 38 由固定类型表排除在火豆溅射外。直击侧 `0x26b1400` 和邻近目标侧 `0x26b181c` 都查询此表。直击伤害照常结算，摘头后规则依旧生效。 |
| `IronGargantuar.OnTriggerEnter2D` `0x2274a08` | 同行接触地刺类时，地刺王标签分支结算 150 伤害，其余地刺走普通碾压。地刺王伤害由进入碰撞触发，保持接触则不重复扣韧性。 |
| `IronGargantuar.OnTriggerStay2D` `0x2274b08` → `Zombie.CrashEntity` `0x22e458c` | 依据碰撞体处理路径上的各层植物。常规植物被碾压，抗压标签走每次 `500 × 僵尸等级` 的伤害并使机械巨人后退 1 Unity 单位。对立僵尸每个 0.02 秒物理帧受 `20 × 僵尸等级` 的 `Shieldless` 伤害。基础机械巨人按等级 1 结算。 |

Lua 用同行近身范围近似碰撞，接触玉米加农炮任一格都会碾压整株，并以物理帧时间累计结算对立僵尸的接触伤害。原版动态碰撞体的边缘、少数融合植物的专用反应与头颅离体演出仍待实机核对。 [机械巨人僵尸](https://wiki.biligame.com/pvzrh/机械巨人僵尸)

## 冒险机械保龄球与机械坚果

下列数值来自 4.1 ARM64 指令，地址为相对 `libil2cpp.so` 的 RVA。本轮复核采用静态分析。原版的碰撞体尺寸、屋顶落点和动画时序仍需实机测量。

| 方法 | 4.1 执行分支 |
| --- | --- |
| `MachineNutZombie.InitType` `0x22841a8`，`BodyTakeDamage` `0x22845ac` | 普通关对 0–2 作整数均匀随机，分别为黄、红、蓝。IZ 取红、蓝。以初始韧性的 1/3 和 2/3 为外观阶段边界。掉落种类由出生时的类型决定。 |
| `MachineNutZombie.FixedUpdate` `0x228452c`，`OnTriggerStay2D` `0x2284dec` | 屋顶 Unity 横坐标小于 1.5 时速度倍率每物理帧加 `fixedDeltaTime`，魅惑时固定为 0.5。其他区域倍率为 1。接触韧性达到 1000 的植物时以 0.60 缩减基础滚速，最低 0.20 Unity 单位/秒。成功接触后写入 1 秒冷却。 |
| `MachineNutZombie.DieEvent` `0x22847fc` | 先检查黄眼，再检查换行、魅惑。黄眼掉碎片。红蓝眼在当前格生成火/冰球，并在僵尸横坐标左右各 1 Unity 单位的区间随机散布五个小鬼。换行中的红蓝眼跳过生成，魅惑的红蓝眼只生成友方小鬼。 |
| `ZombieBall.Awake` `0x22e8590`，`Update` `0x22e8698`，`PositionUpdate` `0x22e8820` | 普通球起速向左 0.50 Unity 单位/秒，非诸神 IZ 为 1.00。平地减速 0.25 单位/秒²，屋顶斜坡加速 0.20 单位/秒²，时限 30 秒。平地无碰撞时从 0.50 减到 0，连续积分位移约 0.50 单位。 |
| `ZombieBall.ZombieBallEffect` `0x22e8b54` | 同行敌方地面僵尸接触伤害 20，坚果或抗碾压植物阻挡伤害 500。子弹分支排除普通投掷弹，允许自由弹和超级机枪类的特例。计数在 `0x22e8dac` 自增，紧接着与 `0x1f` 比较，第 31 次拦截时消失。 |
| `Bucket.Start` `0x206da34`，`Update` `0x206e2b4`，`PositionUpdate` `0x206e3ec`，`Pick` `0x206ebb0` | 碎片的起跳速度为向上 4、横向随机 −1.5 到 1.5，重力 9.8。掉落高度和场景边界共同限制落点。存在超过 4 秒后开始闪烁，超过 8 秒且未持有时销毁。 |
| `MachineNut.TurnStatus` `0x214a59c`，`DieEvent` `0x214ab28`，`LimHealth` `0x214abe0` | 切换冰火形态时回复 3000，韧性上限为基础值的四倍。冰形态死亡时调用 4 秒冰冻，火形态死亡时调用 1800 伤害火线。 |

## 配方关 `1034` 寒冰射手

难度 2，速度 ×1.00。从开局放任出怪至第 9 波，未摆植物。小推车自行触发，因此后期样本包含自然清怪造成的提前出波。

| 调用或状态 | 运行时读取 |
| --- | --- |
| `ExploreDataManager.GetExploreData(1034)` → `Board.SetUniqueLevel` | 应用前棋盘阳光 **500**、当前首波倒计时 **15**。应用后阳光 **0**、首波倒计时 **5**、波间 **20**。`BoardConfig.firstWaveArrivedTimer` 仍为 **15**，当局首波读取的是 `Board.timeUntilNextWave`。配置层生命倍率 **1**、速度字段 **0**。 |
| `InitZombieList.InitZombie` → `Board.Start` → `Board.SetPrePlants` | 出怪候选以 `LevelType=4`、`levelNumber=1034`、地图枚举 **0** 初始化。进入 `Board.Start` 时，最大波数已经设成 **20**。`SetPrePlants` 读取 **5** 条预置。 |
| `ConveyManager.GetCardPool`、`Glove.Start` | 带读取 **9** 个卡池条目并保留重复项。`BoardConfig.conveyInterval` 仍是 **6**，实际 `ConveyManager.interval` 为 **5.5**。手套 `fullCD=10`、初始 `CD=10`、`coolSpeed=1`。本次未使用卡，抽卡事件累计到 **13** 次后停止，直到倒在第 9 波仍未追加。 |
| `BoardSpawner.SummonZombies` → `CreateZombie.SetZombie` | 首波普僵 **270/270 HP**、伤害 **50**、初始速度标量 **1.02387**。第二波观测到一只 **270 HP**、一类护甲 **370** 的敌人。第三波观测到一只 **270 HP**、二类护甲 **1100** 的敌人。类型、行和随机速度以每局事件为准。 |
| `Board.NewZombieUpdate` | 普通出波后倒计时重置为 **20**。第 1、2、3 波生成时的 `holdOnTime` 分别为 **5.01667、25.01661、45.01632**，说明普通发怪可以跨波累计。第 7 波小推车清怪后，相邻采样观察到剩余倒计时 **7.96667 → 1.43333**、`holdOnTime` **33.86650 → 0.36667**。ARM64 `0x208b148–0x208b1fc` 确认比较的是 `holdOnTime > 4.2`，执行缩短时取 `min(剩余倒计时, 1.8)` 并清零累计值。第 9 波生成后 `zombieSpawnHealth=0`。 |

## 配方关 `1116` 冰瓜的末波分支

`1116` 的配表 `maxWave=39`。复核同一 APK 的 `Board.NewZombieUpdate` 指令后，普通入口的执行顺序如下。

- `0x208b2a0–0x208b2c8` 用递增前的波号判断是否进入整十波警报分支。把当前波 **9、19、29、38** 代入该段的 32 位乘加、循环右移和无符号比较，前三项跳到 `0x208b408`，**38** 直接走普通派兵的递增入口。
- `0x208b408–0x208b570` 处理旗帜事件、警报状态和等待时间。`0x208b578–0x208b584` 才将当前波号加 1。末波检查位于 `0x208b624–0x208b62c`，此时将递增后的波号与 `maxWave` 比较。
- 普通 `1116` 从第 **38** 波进入第 **39** 波时直接进入末波分支，跳过整十波警报等待。这个结论来自 APK 指令和配表。本轮 MuMu 测试实例启动后未报告 Android 进程就绪，尚未录制原版第 39 波的画面与附加派兵。

## IZ `101` 光茵荏苒

- `Board.InitIZSettings` 进场时阳光从 **500** 覆盖为 **300**。`BrainManager.SetBrain` 为 0 基行 **0–4** 各创建 **300 HP** 的脑子。随后关卡红线值 **3** 对应 `Board.SetRedLine` 的实参 **2**。当局 `minOriginalSpeed` 与 `maxOriginalSpeed` 均为 **1.3**，两只普僵生成时的 `theOriginSpeed` 也都是 **1.3**。
- `Mouse.LeftClickWithSomeThing` 记录一次 0 基列 **1**、世界横坐标 **-3.55556** 的线左输入。它成功创建普僵并扣 **50** 阳光。正常线右输入样本为 0 基列 **3**、横坐标 **-0.74074**，同样扣 **50**。`Mouse.TryToSetZombieByCard` 的普通 IZ 分支把出生列取为 `max(点击列, redLineColumn)`，按 `1.35 × 出生列 − 4.8` 计算传给 `CreateZombie.SetZombie` 的横坐标。手套正携带僵尸、蹦极僵尸（45）、黄金蹦极僵尸（63）跳过这一段钳制。其他落点校验仍在各自分支执行。指令地址为 `0x2322dcc–0x2322e84`，普通 IZ 创建调用位于 `0x2323218`。
- 两株植物死亡后，`Plant.GiveSunInIZ` 分别对应类型 **1** 和 **1033**。`CoinSun.SetCost` 对普通向日葵生成 **8** 个、双子向日葵生成 **12** 个对象，每枚面额 **25**。两次部署共扣 **100**，阳光从 **300** 最终到 **700**。
- 两只普僵各调用 `Zombie.AttackBrain` **6** 次，每次 **50**。两路脑子都是 **300 → 250 → 200 → 150 → 100 → 50 → 0**，随后各触发一次 `Brain.DieEvent`。Lua 已按逐口伤害结算，接触到第一口的精确动画时点仍待核对。

普通横移还受动画影响。`Zombie.MoveXUpdate` 在 `0x22dcc80` 调用 `Animator.get_deltaPosition`，随后累加到 `_accumulatedRootMotionDelta`。因此初始速度标量和录像测得的格/秒之间要经过具体步态与动画时序。 [录像的位移样本](fusion-4.1-numbers.md#iz-101-光茵荏苒对局样本)

## IZ `308` 的卡池差异

`308CustomIZ3-5-1` 的 APK TextAsset 重复写了 `zombietTypes`，按文件顺序分别是 `[304]`（`BlackFootball_b`）和 `[213]`（`ObsidianImpZombie`）。当前仓库快照保留后一处。原版 `CustomIZManager.LoadLevelData` 读取 TextAsset 并反序列化后，`GetCustomIZData("3-5-1")` 返回前一处 `[304]`。进入「推波助澜 3-5-1」后，自选界面显示唯一一张 **0 费**卡。逐关验收应使用 `[304]`。

以保留键顺序及重复项的方式重新解析全部 **297** 份 TextAsset，只有 `308` 含重复键。该关 `theSun` 也写了两次，两处均为 **0**。`dropSunPerPlant=0` 和 `redlineColumn=-20` 同样与运行时一致。

该关有 **6 路**和 **30 条**植物预置。`Board.InitIZSettings` 结束时敌人数为 0，随后在玩家未放卡的情况下出现一批 **10** 次 `CreateZombie.SetZombie` 调用，类型均为 **110**（`RandomPlusZombie`）。初始本体 **270 HP**、一类护甲 **720**。这批自动生成与玩家卡池分别记录，进场提示也明确说明本关会自动推进。尚未记录自动脚本的完整结束条件。
