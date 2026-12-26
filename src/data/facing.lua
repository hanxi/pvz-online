-- 竖版方向匹配美术（植物朝上 / 僵尸朝下）的实体映射。
-- 精灵名来自 build/clay/fx/facing/<实体>_<朝向>.png：走现有图集与流式分包链
-- （tools/atlas_plan.py 把 fx_facing_* 并入该实体自己的部件组，不进公共 battle_00），不手改生成物。
-- 没有映射的实体继续用侧视骨架占位，Actors.facing_placeholder 会标出来。
-- 僵尸只画「完整形态」：掉防具/道具、掉臂、死亡时 src/view/actors.lua 会退回骨架。
local art = {
	-- 植物：背面朝上（朝屏幕上方，即僵尸来的方向）
	PeaShooter = { up = "fx_facing_PeaShooter_up" },
	SunFlower = { up = "fx_facing_SunFlower_up" },
	WallNut = { up = "fx_facing_WallNut_up" },
	CherryBomb = { up = "fx_facing_CherryBomb_up" },
	SnowPea = { up = "fx_facing_SnowPea_up" },
	SnowPeaShooter = { up = "fx_facing_SnowPea_up" }, -- SnowPea 的真值 id（src/battle/units.lua）
	SmallPuff = { up = "fx_facing_SmallPuff_up" },
	IceShroom = { up = "fx_facing_IceShroom_up" },
	TorchWood = { up = "fx_facing_TorchWood_up" },
	Jalapeno = { up = "fx_facing_Jalapeno_up" },
	Squash = { up = "fx_facing_Squash_up" },
	ThreePeater = { up = "fx_facing_ThreePeater_up" },
	DoubleShooter = { up = "fx_facing_DoubleShooter_up" },
	-- 第二批：按各关出现频次补齐的高频植物（外观对照 gen/rigs 侧视骨架生成）。
	LilyPad = { up = "fx_facing_LilyPad_up" },
	Pot = { up = "fx_facing_Pot_up" },
	TwinFlower = { up = "fx_facing_TwinFlower_up" },
	DoomShroom = { up = "fx_facing_DoomShroom_up" },
	SunShroom = { up = "fx_facing_SunShroom_up" },
	SunPot = { up = "fx_facing_SunPot_up" },
	EndoFlame = { up = "fx_facing_EndoFlame_up" },
	PuffNut = { up = "fx_facing_PuffNut_up" },
	BlowerPumpkin = { up = "fx_facing_BlowerPumpkin_up" },
	StarFruit = { up = "fx_facing_StarFruit_up" },
	Pumpkin = { up = "fx_facing_Pumpkin_up" },
	Marigold = { up = "fx_facing_Marigold_up" },
	Garlic = { up = "fx_facing_Garlic_up" },
	PresentZombie = { up = "fx_facing_PresentZombie_up" },
	-- 第四批：关卡里成片预置的变体植物（礼盒/花盆/蘑菇变体）。
	SnowPresent = { up = "fx_facing_SnowPresent_up" },
	LanternPot = { up = "fx_facing_LanternPot_up" },
	NutBlover = { up = "fx_facing_NutBlover_up" },
	BigSunShroom = { up = "fx_facing_BigSunShroom_up" },
	Cornpult = { up = "fx_facing_Cornpult_up" },
	SilverPot = { up = "fx_facing_SilverPot_up" },
	SunSquash = { up = "fx_facing_SunSquash_up" },
	ScaredyDoom = { up = "fx_facing_ScaredyDoom_up" },
	FumeShroom = { up = "fx_facing_FumeShroom_up" },
	GarlicPot = { up = "fx_facing_GarlicPot_up" },
	SmallIceShroom = { up = "fx_facing_SmallIceShroom_up" },
	HypnoPumpkin = { up = "fx_facing_HypnoPumpkin_up" },
	PotatoPumpkin = { up = "fx_facing_PotatoPumpkin_up" },
	-- 第五批：按各关出现频次补齐的高频植物。
	CornPuff = { up = "fx_facing_CornPuff_up" },
	DoomSquash = { up = "fx_facing_DoomSquash_up" },
	HypnoShroom = { up = "fx_facing_HypnoShroom_up" },
	SunSeaShroom = { up = "fx_facing_SunSeaShroom_up" },
	StarPumpkin = { up = "fx_facing_StarPumpkin_up" },
	SunMagnet = { up = "fx_facing_SunMagnet_up" },
	SuperCherryShooter = { up = "fx_facing_SuperCherryShooter_up" },
	Cabbagepult = { up = "fx_facing_Cabbagepult_up" },
	SeaShroom = { up = "fx_facing_SeaShroom_up" },
	CherryNut = { up = "fx_facing_CherryNut_up" },
	ScaredyShroom = { up = "fx_facing_ScaredyShroom_up" },
	LanternPumpkin = { up = "fx_facing_LanternPumpkin_up" },
	TallNut = { up = "fx_facing_TallNut_up" },
	PeaBlover = { up = "fx_facing_PeaBlover_up" },
	MagnetPumpkin = { up = "fx_facing_MagnetPumpkin_up" },
	UmbrellaPot = { up = "fx_facing_UmbrellaPot_up" },
	BloverUmbrella = { up = "fx_facing_BloverUmbrella_up" },
	IcePot = { up = "fx_facing_IcePot_up" },
	SunNut = { up = "fx_facing_SunNut_up" },
	PuffSeaShroom = { up = "fx_facing_PuffSeaShroom_up" },
	-- 僵尸：正面朝下（朝屏幕下方，即植物防线）
	NormalZombie = { down = "fx_facing_NormalZombie_down" },
	ConeZombie = { down = "fx_facing_ConeZombie_down" },
	FlagZombie = { down = "fx_facing_FlagZombie_down" },
	BucketZombie = { down = "fx_facing_BucketZombie_down" },
	PaperZombie = { down = "fx_facing_PaperZombie_down" },
	DoorZombie = { down = "fx_facing_DoorZombie_down" },
	FootballZombie = { down = "fx_facing_FootballZombie_down" },
	PolevaulterZombie = { down = "fx_facing_PolevaulterZombie_down" },
	-- 第二批：按各关出现频次补齐的高频僵尸。
	ProtalZombie = { down = "fx_facing_ProtalZombie_down" },
	PeaShooterZombie = { down = "fx_facing_PeaShooterZombie_down" },
	BucketNutZombie = { down = "fx_facing_BucketNutZombie_down" },
	BalloonZombie = { down = "fx_facing_BalloonZombie_down" },
	SnorkleZombie = { down = "fx_facing_SnorkleZombie_down" },
	WallNutZombie = { down = "fx_facing_WallNutZombie_down" },
	-- 第三批：按刷怪次数补齐的高频僵尸。
	CherryShooterZombie = { down = "fx_facing_CherryShooterZombie_down" },
	SandJackson = { down = "fx_facing_SandJackson_down" },
	DollDiamond = { down = "fx_facing_DollDiamond_down" },
	DancePolZombie2 = { down = "fx_facing_DancePolZombie2_down" },
	MiniSnowMonster = { down = "fx_facing_MiniSnowMonster_down" },
	DolphinPaper = { down = "fx_facing_DolphinPaper_down" },
	TallNutFootballZombie = { down = "fx_facing_TallNutFootballZombie_down" },
	TallIceNutZombie = { down = "fx_facing_TallIceNutZombie_down" },
	MinerZombie = { down = "fx_facing_MinerZombie_down" },
	LadderZombie = { down = "fx_facing_LadderZombie_down" },
	-- 第五批：按刷怪次数补齐的高频僵尸。
	SuperDriver = { down = "fx_facing_SuperDriver_down" },
	DriverZombie = { down = "fx_facing_DriverZombie_down" },
	IronGargantuar = { down = "fx_facing_IronGargantuar_down" },
	ZombieDuck = { down = "fx_facing_ZombieDuck_down" },
	Gargantuar = { down = "fx_facing_Gargantuar_down" },
	FootballDolphin = { down = "fx_facing_FootballDolphin_down" },
	IronRedGargantuar = { down = "fx_facing_IronRedGargantuar_down" },
	DollSilver = { down = "fx_facing_DollSilver_down" },
	TallFireNutZombie = { down = "fx_facing_TallFireNutZombie_down" },
	IronPeaZombie = { down = "fx_facing_IronPeaZombie_down" },
	CatapultZombie = { down = "fx_facing_CatapultZombie_down" },
	DollGold = { down = "fx_facing_DollGold_down" },
	IronPeaDoorZombie = { down = "fx_facing_IronPeaDoorZombie_down" },
	Dolphinrider = { down = "fx_facing_Dolphinrider_down" },
	ConeZombieDuck = { down = "fx_facing_ConeZombieDuck_down" },
	ElitePaperZombie = { down = "fx_facing_ElitePaperZombie_down" },
	SnowNormalZombie = { down = "fx_facing_SnowNormalZombie_down" },
	RedGargantuar = { down = "fx_facing_RedGargantuar_down" },
	SnowBucketZombie = { down = "fx_facing_SnowBucketZombie_down" },
}

-- 新主题的方向图来自切层清单，旧表继续提供别名。
local ok, layers = pcall(require, "gen.data.facing_layers")
if ok and type(layers) == "table" then
	for key in pairs(layers) do
		local kind, facing = key:match("^(.+)_(%a+)$")
		if (facing == "up" or facing == "down") and kind ~= "LawnMower" and kind ~= "PoolCleaner" then
			art[kind] = art[kind] or {}
			art[kind][facing] = "fx_facing_" .. key
		end
	end
end
return art
