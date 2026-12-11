# 我是僵尸（IZ）模式

92 个 CustomIZ 关与 205 个普通关共用 `World`（`src/battle/world.lua`），
区别只在 `level.mode == "iz"`：

| 项目 | 普通关 | IZ 关 |
| --- | --- | --- |
| 玩家操作 | 种植物 | 花阳光放僵尸 |
| 防守方 | 无 | `izPlants` 预置，血量取客户端 `thePlantHealth` |
| 割草机 | 每行一台 | 没有（`world.mowers = {}`） |
| 阳光 | 天降 + 产阳光植物 | 开场 `theSun` + 啃植物 |
| 胜负 | 波次走完且清场 | 吃到 `rows` 个脑子；没阳光且场上没僵尸即失败 |

## 规则

- **投放**：客户端 `redlineColumn`（0 基）是红线，代码用
  `World:can_place_zombie(kind,row,col)` 判 `col >= redlineColumn + 1`；
  允许落在已有植物的格子上。
- **啃植物换阳光**：客户端 `dropSunPerPlant` 几乎全是 0；为 0 时按植物售价 50%
  结算并保底 25（`iz_plant_sun`）。`PVZ_IZ_DROP_FACTOR` 只用于调平衡扫参。
- **植物僵尸**：边走向左开火（`dir = -1`），打该行最靠右的植物；被坚果墙挡住时
  能隔墙打。
- **冲刺僵尸**：遇到第一棵植物翻越一次；目标 `max_hp >= 3000`（高坚果/超级坚果）
  则被挡住。

## 难度基线

`tests/modes.lua` 用「最便宜僵尸、逐道轮流放、投在红线左端」扫 92 关：

```
IZ 基准通关率: 34/92        # make test 以 >= 20 为底线，掉线即失败
```

客户端关卡按它自己的「推荐难度」调过，本作没有复制那套系数，所以僵尸血量/植物 DPS
与作者调参环境不完全一致；部分关（如 1-5-x 的坚果墙阵）需要多步策略，固定打法打不通
是正常现象。`make autotest --stage <IZ id>` 只断言「无 ERROR / 有明确结果」，不把通关
当门禁。

排查：

```sh
lua tests/modes.lua
PVZ_SCENE=battle PVZ_STAGE=101 PVZ_AUTOPLAY=1 PVZ_DEBUG=1 ./run.sh
make autotest ARGS="--stage 101"
```
