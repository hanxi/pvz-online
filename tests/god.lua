-- 「诸神：进化」门禁：静态数据、品质/保底、结算、购买回滚、局内奖励与护盾复活。
package.path = "./?.lua;" .. package.path

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end
local function eq(name, got, want)
	check(name, got == want, ("got=%s want=%s"):format(tostring(got), tostring(want)))
end

local God = require "src.modes.god"
local Save = require "src.save"
local World = require "src.battle.world"
local Host = require "src.battle.host"
local Rules = require "src.battle.rules"

local TMP = "/tmp/pvz-god-test.json"
os.remove(TMP)
Save.reset()
Save.PATH = TMP

-- 1) 静态数据与难度/进程门槛
print("[static]")
eq("20 个根节点", #God.roots, 20)
eq("113 个植物条目", (function() local n = 0 for _ in pairs(God.plants) do n = n + 1 end return n end)(), 113)
eq("86 条升级边", (function() local n = 0 for _, list in pairs(God.edges) do n = n + #list end return n end)(), 86)
eq("45 条升级路线", #God.routes, 45)
eq("79 条图鉴目录条目", #God.entries, 79)
eq("豌豆射手首条路线是樱桃机枪", table.concat(God.first_route("Peashooter"), ">"),
	"Peashooter>CherryGatling>UltimateGatling")
eq("土豆雷首条路线", God.first_route_string("PotatoMine"), "PotatoMine>PeaMine>ThreeMine")
check("初始已解锁 5 个基础植物", (function()
	local sh = God.ensure_shooting(God.default_shooting())
	local n = 0
	for _, root in ipairs(God.roots) do if God.plant_unlocked(sh, root) then n = n + 1 end end
	return n == 5 and God.plant_unlocked(sh, "Peashooter") and God.plant_unlocked(sh, "StarFruit")
end)())
do
	local sh = God.ensure_shooting(God.default_shooting())
	check("简单可选，普通未通关不可选", God.difficulty_unlocked(sh, "easy")
		and not God.difficulty_unlocked(sh, "normal") and not God.difficulty_unlocked(sh, "hell"))
	check("大帅未通关不可选", God.process_unlocked(sh, "god")
		and not God.process_unlocked(sh, "marshal") and not God.process_unlocked(sh, "endless"))
	sh.difficultyClears.easy = 1
	sh.processClears.god = 1
	sh.totalClears = 19
	check("简单通关解锁普通", God.difficulty_unlocked(sh, "normal"))
	check("诸神通关解锁大帅", God.process_unlocked(sh, "marshal"))
	check("19 胜尚未解锁无尽", not God.process_unlocked(sh, "endless"))
	sh.totalClears = 20
	sh.difficultyClears.normal = 1
	sh.processClears.marshal = 1
	check("20 胜解锁无尽，困难/僵王解锁", God.process_unlocked(sh, "endless")
		and God.difficulty_unlocked(sh, "hard") and God.process_unlocked(sh, "king"))
	sh.difficultyClears.hard = 1
	sh.processClears.king = 1
	check("困难/僵王解锁炼狱/黄金僵王", God.difficulty_unlocked(sh, "hell")
		and God.process_unlocked(sh, "gold"))
end

-- 2) 品质、保底与概率
print("[quality]")
do
	local w, sum = God.quality_weights(0)
	check("零幸运权重 65/23/10/2", w.wood == 65 and w.silver == 23 and w.gold == 10 and w.diamond == 2 and sum == 100)
	local w100 = God.quality_weights(100)
	check("幸运 100 权重按 1.15/1.25/1.35/1.75 修正",
		math.abs(w100.wood - 65 * 1.15) < 1e-9
		and math.abs(w100.silver - 23 * 1.25) < 1e-9
		and math.abs(w100.gold - 10 * 1.35) < 1e-9
		and math.abs(w100.diamond - 2 * 1.75) < 1e-9)
	check("15% 概率随幸运修正", math.abs(God.luck_chance(0.15, 100) - 0.15 * 1.3) < 1e-9)
	check("专家邀请 1% × 幸运因子", math.abs(God.expert_chance(250) - 0.0175) < 1e-9)
	check("保底阈值按幸运缩短", God.guarantee_threshold(0) == 50
		and God.guarantee_threshold(100) < 50)
	-- 固定摇到木头：连续 49 次木头，第 50 次必出钻石
	local state = { drought = 0 }
	local wood_roll = function() return 1 end
	local got_diamond_at
	for i = 1, 60 do
		local key = God.quality_draw(wood_roll, 0, state)
		if key == "diamond" then got_diamond_at = i; break end
	end
	eq("保底在第 50 次触发钻石", got_diamond_at, 50)
	eq("保底触发后计数清零", state.drought, 0)
	check("保护护盾 5000/10000/15000/25000", God.shield_for_quality("wood") == 5000
		and God.shield_for_quality("silver") == 10000
		and God.shield_for_quality("gold") == 15000
		and God.shield_for_quality("diamond") == 25000)
	eq("豌豆/随机编队品质后 ×10 变体", God.shield_for_quality("wood", { variant = true }), 50000)
	check("复活减时 10/20/30/50%", God.revive_reduction("wood") == 0.10
		and God.revive_reduction("silver") == 0.20
		and God.revive_reduction("gold") == 0.30
		and God.revive_reduction("diamond") == 0.50)
	eq("中点取偶 25/50", God.round_half_even(0.5), 0)
	eq("交易刷新预算 round(幸运/50)-1", God.trade_refresh_limit(250), 4)
end

-- 3) 结算公式（文档样本）
print("[settlement]")
eq("首轮 14 波失败 0", God.settle("god", 1, 14, "lose"), 0)
eq("首轮 15 波失败 1", God.settle("god", 1, 15, "lose"), 1)
eq("首轮 60 波失败 7", God.settle("god", 1, 60, "lose"), 7)
eq("僵王第 2 位面 20 波失败 22", God.settle("king", 2, 20, "lose"), 22)
eq("四档胜利 25/50/75/100", God.settle("god", 1, 100, "win")
	+ God.settle("marshal", 1, 100, "win") + God.settle("king", 2, 100, "win")
	+ God.settle("gold", 3, 100, "win"), 250)
eq("首轮 19 波失败 2", God.settle("god", 1, 19, "lose"), 2)
eq("主动放弃 0", God.settle("god", 1, 100, "abandon"), 0)
eq("无尽有限公式返回 0", God.settle("endless", 1, 100, "win"), 0)
eq("炼狱独立关卡 300 波 / 150 币", God.settle("god", 3, 100, "win", { hell = true }), 150)
eq("无尽每轮 25 币且同轮不重复", (function()
	local a, p1 = God.endless_round_settle(0, 1, 100)
	local b, p2 = God.endless_round_settle(p1, 1, 100)
	local c, p3 = God.endless_round_settle(p2, 2, 100)
	return a + b + c == 50 and p1 == 1 and p3 == 2
end)() == true, true)

-- 4) 木桩分摊文档样本
print("[stump]")
do
	local t1 = { { hp = 270 }, { hp = 1080 } }
	God.stump_split(101, t1, 1)
	check("首阶 101 分摊 30/30", t1[1].damage == 30 and t1[2].damage == 30)
	local t2 = { { hp = 270 }, { hp = 1080 } }
	God.stump_split(101, t2, 2)
	check("二阶 101 分摊 50/50", t2[1].damage == 50 and t2[2].damage == 50)
	local t4 = { { hp = 270 }, { hp = 1080 } }
	God.stump_split(101, t4, 4)
	check("满阶 101 分摊 50/151", t4[1].damage == 50 and t4[2].damage == 151)
end

-- 5) 图鉴购买与存盘回滚
print("[purchase]")
do
	Save.reset()
	os.remove(TMP)
	local sh = Save.shooting()
	sh.godCoins = 452
	local ok, cost = Save.god_buy("plant", "PotatoMine")
	check("100 币解锁土豆雷", ok and cost == 100 and Save.god_coins() == 352
		and God.plant_unlocked(Save.shooting(), "PotatoMine")
		and Save.shooting().unlockedRoutes["PotatoMine>PeaMine>ThreeMine"] == true)
	local ok2 = Save.god_buy("route", "Peashooter>LanternSplit>UltimateLanternSplit")
	check("50 币解锁流光路线", ok2 and Save.god_coins() == 302
		and God.edge_unlocked(Save.shooting(), "Peashooter", "LanternSplit"))
	local ok3 = Save.god_buy("tactic_max", "Tactics:Shooting_木桩Max")
	check("300 币解锁木桩满阶", ok3 and Save.god_coins() == 2
		and Save.shooting().unlockedTacticMaxEntries["Tactics:Shooting_木桩Max"] == true)
	local ok4, cost4, reason4 = Save.god_buy("plant", "Chomper")
	check("余额不足拒绝", not ok4 and cost4 == 100 and reason4 == "coins" and Save.god_coins() == 2)
	-- 落盘失败要恢复原币与解锁集合
	local snapshot = { coins = Save.god_coins(), unlocked = Save.shooting().unlockedPlants.WallNut }
	Save.godCoinsForTest = nil
	Save.shooting().godCoins = 1000
	Save.PATH = "/root/pvz/tmp"
	local ok5, _, reason5 = Save.god_buy("plant", "Chomper")
	check("存盘失败回滚余额与解锁", not ok5 and reason5 == "save"
		and Save.god_coins() == 1000 and not God.plant_unlocked(Save.shooting(), "Chomper"))
	Save.PATH = TMP
	Save.shooting().godCoins = snapshot.coins
end

-- 6) 局内奖励/护盾/复活/升级
print("[run]")
local function new_world(opts)
	opts = opts or {}
	local cfg = {
		difficulty = opts.difficulty or "easy",
		process = opts.process or "god",
		starter = opts.starter or "Peashooter",
		hell = opts.hell,
		seed = 12345,
		wave_interval = 999999,
		first_delay = 999999,
	}
	local level = God.plan(cfg)
	local world = World.new(level)
	world.god:begin()
	world.rng = opts.rng or function(n) return 1 end
	world.god.rng_original = nil
	return world
end

do
	local w = new_world()
	local god = w.god
	check("开局在左上格创建首株", #w.plants == 1 and w.plants[1].kind == "PeaShooter"
		and w.plants[1].col == 1 and w.plants[1].row == 1 and w.plants[1].max_hp == 1500)
	eq("简单难度刷新预算 +5", god.refresh, 5)
	eq("简单难度基础僵尸韧性倍率 1", god.diff.hp_mult, 1)
	eq("标准复活初始 3000ms", god.standard_ms, 3000)
	w.god.wave = 4
	w.god:open_reward("normal")
	local menu = god.menu
	check("第 4 波开窗且最多 5 项", menu and #menu.options >= 2 and #menu.options <= 5)
	local kinds = {}
	for _, o in ipairs(menu.options) do kinds[o.type] = o end
	check("候选包含升级/保护/复活/新植物", kinds.upgrade and kinds.protection
		and kinds.revive and kinds.recruit)
	-- 选择保护：立即给场上 + 记录累计
	local prot = kinds.protection
	local protect_idx
	for i, o in ipairs(menu.options) do if o == prot then protect_idx = i end end
	god:choose(protect_idx)
	eq("护盾累计 5000", god.shield_total, 5000)
	eq("场上植物获得 5000 护盾", w.plants[1].shield, 5000)
	-- 新植物二级菜单
	god.wave = 8
	god:open_reward("normal")
	menu = god.menu
	local recruit_idx
	for i, o in ipairs(menu.options) do if o.type == "recruit" then recruit_idx = i end end
	check("第 8 波有招募入口", recruit_idx ~= nil)
	god:choose(recruit_idx)
	check("招募进入二级菜单且刷新 0", god.menu and god.menu.kind == "recruit"
		and (god.menu.refresh or 0) == 0)
	check("二级菜单列出已解锁未拥有植物", #god.menu.options >= 4)
	god:choose_recruit("StarFruit")
	check("招募后左上格创建星果并重新开窗", #w.plants == 2
		and w.plants[2].kind == "StarFruit" and w.plants[2].col == 1 and w.plants[2].row == 1
		and god.menu and god.menu.kind == "reward")
	check("新植物获得累计护盾 5000", w.plants[2].shield == 5000)
	god.menu = nil
	-- 补满 5 人后普通招募消失
	for _, kind in ipairs({ "WallNut", "SmallPuff", "Cactus" }) do god:get_new_plant(kind) end
	eq("人数上限 5（含待复活）", god:owned_count(), 5)
	w.rng = function() return 1 end
	god.wave = 12
	god:open_reward("normal")
	local has_recruit = false
	for _, o in ipairs(god.menu.options) do if o.type == "recruit" then has_recruit = true end end
	check("满员后普通招募消失", not has_recruit)
	god.menu = nil
end

do
	-- 升级替换：受伤的豌豆射手换满血樱桃机枪，且原株不排复活
	local w = new_world()
	local god = w.god
	local p = w.plants[1]
	p.hp = 1450
	god:add_shield(15000)
	god:apply_upgrade("Peashooter", "CherryGatling")
	eq("升级后只有一株", #w.plants, 1)
	eq("新株类型樱桃机枪", w.plants[1].kind, "CherryGatling")
	check("新株同格、满韧性、继承护盾", w.plants[1].col == 1 and w.plants[1].row == 1
		and w.plants[1].hp == 1500 and w.plants[1].max_hp == 1500
		and w.plants[1].shield == 15000)
	eq("升级不产生待复活记录", #god.pending, 0)
end

do
	-- 待复活升级：改写待复活类型，等待继续，到点按新类型创建
	local w = new_world()
	local god = w.god
	god:add_shield(15000)
	god.standard_ms = 3000
	w:god_damage_plant(w.plants[1], 100000, "zombie_damage")
	check("死亡后进入待复活且保留名额", #god.pending == 1 and god:owned_count() == 1
		and w.plants[1] == nil,
		("pending=%d owned=%d first=%s state=%s shield=%d"):format(#god.pending,
			god:owned_count(), tostring(w.plants[1] and w.plants[1].kind), tostring(w.state),
			god.shield_total))
	local pending = god.pending[1]
	eq("待复活时长为标准 3000", pending.total, 3000)
	god:apply_upgrade("Peashooter", "CherryGatling")
	eq("待复活记录改为目标类型", god.pending[1].kind, "CherryGatling")
	w:tick(1.0)
	check("等待期间不创建植物", #w.plants == 0)
	-- 暂停窗下不推进
	god.menu = { kind = "reward", options = {} }
	local before = god.pending[1].left
	w:tick(5.0)
	eq("奖励窗暂停时复活等待不推进", god.pending[1].left, before)
	god.menu = nil
	w:tick(2.1)
	check("到点从左上格创建樱桃机枪满血并继承护盾", #w.plants == 1
		and w.plants[1].kind == "CherryGatling" and w.plants[1].col == 1 and w.plants[1].row == 1
		and w.plants[1].hp == 1500 and w.plants[1].shield == 15000 and #god.pending == 0)
end

do
	-- 护盾吸收、累计与减时/诅咒
	local w = new_world()
	local god = w.god
	god:add_shield(15000)
	god:add_shield(5000)
	eq("累计护盾 20000", god.shield_total, 20000)
	local p = w.plants[1]
	eq("二选累计后植物护盾 20000", p.shield, 20000)
	w:god_damage_plant(p, 40, "zombie_damage")
	check("护盾先扣本体不变", p.shield == 19960 and p.hp == 1500)
	god:apply_revive({ reduction = 0.30 })
	eq("复活减时 30% -> 2100ms", god.standard_ms, 2100)
	god.nerve_unstable = true
	god:apply_revive({ reduction = 0.0 })
	eq("神魂不稳等待 ×1.5", (function()
		w:god_damage_plant(p, 100000, "zombie_damage")
		return god.pending[1].total
	end)(), 3150)
	god.heavy_debt = true
	w:tick(3.2)
	eq("积重难返复活完成后标准时长 +500", god.standard_ms, 2600)
	god.super_step = true
	local opt = god:make_revive_option()
	god:apply_revive(opt)
	eq("步步高升特殊复活 1ms", god.standard_ms, 1)
end

do
	-- 保护特化
	local w = new_world()
	local god = w.god
	god:apply_protection_special({ key = "crush", shield = 3000 })
	god:apply_protection_special({ key = "explosion", shield = 3000 })
	god:apply_protection_special({ key = "shield_regen", shield = 6000 })
	eq("保护特化累计 12000", god.shield_total, 12000)
	local p = w.plants[1]
	eq("碾压保护免疫碾压", god:absorb_damage(p, 9999, "crush"), 0)
	p.hp = 1000
	w:god_damage_plant(p, 200, "zombie_damage")
	god:update(1.0)
	check("护盾保护持盾回复生命", p.hp > 1000)
end

-- 7) 业火与专家/交易
print("[tactics]")
do
	local w = new_world()
	local god = w.god
	eq("业火 Lv1 第 1 波伤害 745", god:fire_damage_value(1, 100, 1, 1), 745)
	eq("业火 Lv2 第 1 波伤害 1490", god:fire_damage_value(1, 100, 1, 2), 1490)
	eq("业火伤害乘 sqrt(韧性倍率)", god:fire_damage_value(1, 100, 4, 1), 1490)
	-- 命中并击杀普通僵尸 -> 冷却 1 秒
	local z = w:spawn_zombie("NormalZombie", 3)
	local hp = z.hp
	z.x, z.y = 500, 500
	god.fire_level = 1
	god.wave = 1
	god.fire_cd = 0
	local ok, dmg, kills = god:cast_fire(500, 500)
	check("业火命中并击杀僵尸", ok and kills >= 1 and dmg == 745 and god.fire_cd == 1)
	-- 空放 -> 10 秒；三级冷却耗时减半
	god.fire_cd = 0
	god.wave = 1
	w.zombies = {}
	god:cast_fire(500, 500)
	eq("未击杀冷却 10 秒", god.fire_cd, 10)
	god.fire_level = 3
	god:update(1.0)
	eq("三级冷却每帧扣两次 deltaTime", god.fire_cd, 8)
	-- 暂停/奖励窗点击不触发
	god.fire_cd = 0
	god.menu = { kind = "reward", options = {} }
	check("奖励窗打开时不触发业火", not god:cast_fire(500, 500))
	god.menu = nil
	god.paused = true
	check("暂停时不触发业火", not god:cast_fire(500, 500))
	god.paused = false
	-- 终阶：命中植物致死触发每行火线伤害 = 伤害 × (1+词条数) × 0.1
	god.fire_level = 4
	god.fire_cd = 0
	w.zombies = {}
	local dummy = w:spawn_zombie("NormalZombie", 5)
	dummy.x, dummy.y = 420, 420
	dummy.hp, dummy.max_hp = 100000, 100000
	local p = w.plants[1]
	p.x, p.y = 400, 400
	p.hp = 10
	p.shield = 0
	local ok4, dmg4 = god:cast_fire(400, 400)
	check("终阶业火击杀植物并点火线", ok4 and p._removed
		and dummy.hp == 100000 - (dmg4 + math.floor(dmg4 * 2 * 0.1)),
		("ok=%s dmg=%s removed=%s hp=%s"):format(tostring(ok4), tostring(dmg4),
			tostring(p._removed), tostring(dummy.hp)))
end

do
	-- 究极樱桃质变与诅咒
	local w = new_world({ starter = "Peashooter" })
	local god = w.god
	god:create_plant("UltimateGatling", 1, 1)
	eq("力大砖飞：爆炸 2/5 从 600 变 1800", god:cherry_explode_damage(600, 2), 600)
	god.big_brick = true
	check("力大砖飞生效", god:cherry_explode_damage(600, 2) == 1800
		and god:cherry_explode_damage(600, 5) == 1800
		and god:cherry_explode_damage(600, 1) == 600)
	god.total_damage = 10000000
	god.cherry_type_damage = 0
	eq("诅咒反转额外弹伤害按其他植物伤害 0.0001%", god:curse_extra_damage(), 10)
	god.cherry_curse = true
	god.cherry_curse_start = 0
	god.cherry_type_damage = 300000000
	god.curse_timer = 0.5
	god:curse_tick(0.5)
	check("3 亿伤害（含等于）不反转", not god.cherry_curse_reversed)
	god.cherry_type_damage = 300000001
	god.curse_timer = 0.5
	god:curse_tick(0.5)
	check("超过 3 亿反转诅咒", god.cherry_curse_reversed)
	local gatling
	for _, plant in ipairs(w.plants) do
		if plant.kind == "UltimateGatling" then gatling = plant end
	end
	god.cherry_curse_reversed = false
	eq("诅咒期间普通樱桃弹减半", god:projectile_damage(gatling, Rules.plants.UltimateGatling, 600, "pea"), 300)
	god.cherry_curse_reversed = true
	eq("反转后普通樱桃弹恢复 600", god:projectile_damage(gatling, Rules.plants.UltimateGatling, 600, "pea"), 600)
end

do
	-- 究极樱桃专属词条从奖励候选择并应用
	local w = new_world({ starter = "Peashooter" })
	local god = w.god
	god:create_plant("UltimateGatling", 1, 1)
	w.rng = function() return 1 end
	local opts = god:plant_buff_options()
	local by = {}
	for _, o in ipairs(opts) do by[o.buff] = o end
	check("专属词条全部进入候选", by.DamageBuff and by.SpeedBuff
		and by["UltimateGatling+UniqueUpgrade"] and by["UltimateGatling+SuperForceUpgrade"]
		and by["UltimateGatling+CherryCurse"])
	local function choose_opt(opt)
		god.menu = { kind = "reward", options = { opt }, refresh = 0 }
		return god:choose(1)
	end
	choose_opt(by.DamageBuff)
	local gatling = god:has_live_plant("UltimateGatling")
	check("力量木头品质 +30%", math.abs(god.add_damage - 0.30) < 1e-9
		and math.abs(god:projectile_damage(gatling, Rules.plants.UltimateGatling, 600, "pea") - 780) < 1e-6)
	local speed_opt
	for _, o in ipairs(god:plant_buff_options()) do
		if o.buff == "SpeedBuff" then speed_opt = o end
	end
	choose_opt(speed_opt)
	check("速度 +20% 并同步当前植株", math.abs(god.add_speed - 0.20) < 1e-9
		and math.abs(god:has_live_plant("UltimateGatling").god_speed_mult - 1.2) < 1e-9)
	for _ = 1, 10 do
		local opt
		for _, o in ipairs(god:plant_buff_options()) do
			if o.buff == "UltimateGatling+UniqueUpgrade" then opt = o end
		end
		if opt then choose_opt(opt) end
	end
	check("弹道累计 10 次并同步额外发射", god.buff_counts["UltimateGatling+弹道"] == 10
		and god:has_live_plant("UltimateGatling").god_extra_shots == 10)
	local more_shot = false
	for _, o in ipairs(god:plant_buff_options()) do
		if o.buff == "UltimateGatling+UniqueUpgrade" then more_shot = true end
	end
	check("弹道满 10 次后不再出现", not more_shot)
	god.standard_ms = 1
	w:god_damage_plant(god:has_live_plant("UltimateGatling"), 100000, "zombie_damage")
	w:tick(0.002)
	local revived = god:has_live_plant("UltimateGatling")
	check("复活植株保留弹道计数", revived and revived.god_extra_shots == 10)
	local super_opt, curse_opt
	for _, o in ipairs(god:plant_buff_options()) do
		if o.buff == "UltimateGatling+SuperForceUpgrade" then super_opt = o end
		if o.buff == "UltimateGatling+CherryCurse" then curse_opt = o end
	end
	check("质变：力量与诅咒可选", super_opt ~= nil and curse_opt ~= nil)
	choose_opt(super_opt)
	check("质变：力量开启力大砖飞", god.big_brick and god:cherry_explode_damage(600, 2) == 1800)
	god.cherry_type_damage = 1234
	choose_opt(curse_opt)
	check("诅咒记录起点并减伤 50%", god.cherry_curse and god.cherry_curse_start == 1234
		and math.abs(god:projectile_damage(revived, Rules.plants.UltimateGatling, 600, "pea") - 390) < 1e-6)
	-- 品质倍率：黄金档力量 30→90%，速度 20→60%（文档样本）
	local wq = new_world({ starter = "Peashooter" })
	local gq = wq.god
	gq:create_plant("UltimateGatling", 1, 1)
	wq.rng = function(n) if n == 1000000 then return 920000 end return 1 end
	local qopts = {}
	for _, o in ipairs(gq:plant_buff_options()) do qopts[o.buff] = o end
	check("黄金档力量 +90%、速度 +60%", qopts.DamageBuff and qopts.SpeedBuff
		and qopts.DamageBuff.quality == "gold" and qopts.SpeedBuff.quality == "gold"
		and math.abs(qopts.DamageBuff.amount - 0.90) < 1e-9
		and math.abs(qopts.SpeedBuff.amount - 0.60) < 1e-9)
end

do
	-- 诸神新植物弹道贴图与命中粒子（APK 补导的 CherryBullet / GreenCherrySplat）。
	local w = new_world()
	local god = w.god
	local p = god:create_plant("UltimateGatling", 1, 1)
	local z = w:spawn_zombie("NormalZombie", 1)
	z.hp, z.max_hp = 100000, 100000
	w.rng = function() return 1 end
	local fired = w:fire_projectile(p, Rules.plants.UltimateGatling, "shoot")
	local shot = w.projectiles[#w.projectiles]
	check("究极樱桃射手使用樱桃弹贴图与命中特效", fired and shot
		and shot.art == "fx_projectiles_CherryBullet" and shot.hit_kind == "cherry_splat")
	check("Jala 射手使用火弹贴图", Rules.shot_art.JalaGatling == "fx_projectiles_FireBullet"
		and Rules.shot_art.UltimateJalaGatling == "fx_projectiles_DragonBullet"
		and Rules.shot_hit.UltimateJalaGatling == "fire_splat")
end

do
	-- 专家邀请：最多 3 项、可重复、满员仍可加、排除已获得
	local w = new_world()
	local god = w.god
	for _, kind in ipairs({ "WallNut", "SmallPuff", "Cactus", "StarFruit" }) do god:get_new_plant(kind) end
	eq("普通阵容满员 5", god:owned_count(), 5)
	god.experts_gained = {}
	local opts = god:build_expert_options()
	check("专家菜单最多 3 项且允许重复", #opts == 3 and opts[1].plant == opts[2].plant)
	local chosen = opts[1].plant
	god.menu = { kind = "expert", options = opts, refresh = 1, can_refresh = true }
	god:choose_expert(1)
	check("专家邀请满员仍可加植物", god:owned_count() == 6
		and god.experts_gained[chosen] == true and god.menu == nil)
	god.menu = { kind = "expert", options = opts, refresh = 1 }
	god:refresh_menu()
	check("专家刷新消耗共用预算", god.menu.refresh == 0)
	god.choose_expert = nil
end

do
	-- 交易·孤注一掷与刷新
	local w = new_world()
	local god = w.god
	god.trade = true
	god.luck = 250
	god.luck_cap = 900
	eq("交易预算 max(0,round(幸运/50)-1)", God.trade_refresh_limit(god.luck), 4)
	god.wave = 4
	local saved_rng = w.rng
	w.rng = function(n) return 1 end
	god:open_reward("normal")
	eq("交易开窗预算重算", god.menu.refresh, 4)
	local before = god.luck
	god:refresh_menu()
	check("刷新消耗 1 次预算与 50 幸运", god.menu.refresh == 3 and god.luck == before - 50)
	w.rng = saved_rng
	god.menu = nil
end

-- 8) 波次、位面、炼狱额外窗与结算写入
print("[flow]")
do
	local w = new_world()
	local god = w.god
	god.wave = 0
	god.wave_interval = 0.1
	god.wave_timer = 0.05
	god:update_waves(0.1)
	eq("第一波开始", god.wave, 1)
	check("第 1 波不开奖励窗", god.menu == nil)
	-- 推进到第 4 波
	god.wave_timer = 0.05
	for _ = 1, 3 do
		if god.menu then god.menu = nil end
		god.wave_timer = 0.05
		god:update_waves(0.1)
	end
	eq("第 4 波开普通奖励窗", god.wave, 4)
	check("第 4 波弹窗暂停世界", god.menu ~= nil and w.god:blocks_tick())
	local t = w.time
	w:tick(1)
	eq("弹窗期间 World:tick 不推进", w.time, t)
	god.menu = nil
end

do
	local w = new_world({ hell = true })
	local god = w.god
	god.plane = 1
	god.curse_points = 100
	god.luck = 25
	god:start_wave(10)
	check("炼狱第一位面第 10 波额外开窗且刷新 0",
		god.menu and god.menu.reason == "lucky" and god.menu.refresh == 0
		and god.luck == 25)
	god.menu = nil
	god:start_wave(50)
	check("炼狱第 50 波额外开窗", god.menu and god.menu.reason == "lucky")
	god.menu = nil
	god.plane = 2
	god:start_wave(10)
	check("第二位面第 10 波无额外窗", god.menu == nil)
end

do
	-- 位面/领袖映射
	local function maps(proc)
		local w = new_world({ process = proc })
		local g = w.god
		local out = {}
		for plane = 1, 5 do
			out[#out + 1] = tostring(g:map_for_plane(plane)) .. ":" .. g:boss_for_plane(plane)
		end
		return table.concat(out, ",")
	end
	eq("僵王 2 位面地图/领袖", (function()
		local w = new_world({ process = "king" })
		local g = w.god
		return tostring(g:map_for_plane(1)) .. ":" .. g:boss_for_plane(1) .. ","
			.. tostring(g:map_for_plane(2)) .. ":" .. g:boss_for_plane(2)
	end)(), "0:HorseBoss,1:ZombieBoss")
	local wend = new_world({ process = "endless" })
	check("无尽地图 0/1/43 与领袖", wend.god:map_for_plane(1) == 0
		and wend.god:boss_for_plane(1) == "HorseBoss"
		and wend.god:map_for_plane(2) == 1 and wend.god:boss_for_plane(2) == "ZombieBoss"
		and wend.god:map_for_plane(3) == 43 and wend.god:boss_for_plane(3) == "JacksonDriverBoss")
	local wm = new_world({ process = "marshal" })
	check("大帅复仇沼泽开局与三叉戟领袖", wm.god:map_for_plane(1) == 46
		and wm.god:boss_for_plane(1) == "UltimateFootballDrownBoss")
	local wg = new_world({ process = "gold" })
	check("黄金僵王 0/1/41", wg.god:map_for_plane(1) == 0 and wg.god:map_for_plane(3) == 41
		and wg.god:boss_for_plane(3) == "ZombieBoss2")
end

do
	-- 无尽换位面：每轮 25 币、同轮不重复、位面推进保植物
	Save.reset()
	os.remove(TMP)
	Save.PATH = TMP
	local w = new_world({ process = "endless" })
	local god = w.god
	Save.shooting().godCoins = 27
	god.plane = 1
	god.wave = 100
	god.endless_paid_round = 0
	local p = w.plants[1]
	p.shield = 5000
	god.luck = 25
	god:advance_plane()
	check("完成一轮 +25 并立即写盘", Save.god_coins() == 52 and god.plane == 2
		and w.level.sceneKey == "Night")
	check("换图保留植物/护盾/幸运与位面编号", w.plants[1] == p and p.shield == 5000
		and god.luck == 25 and god:map_for_plane(2) == 1)
	Save.reset()
	Save.load()
	eq("换位面后余额已持久化", Save.god_coins(), 52)
	god.wave = 100
	god:advance_plane()
	eq("第二轮 +25 -> 77", Save.god_coins(), 77)
	eq("无尽每完成一轮更新 maxStage", Save.shooting().maxStage, 2)
	-- 重复同轮发币入口应返回 0
	local repeat_coins = God.endless_round_settle(god.endless_paid_round, god.endless_paid_round, 100)
	eq("同一轮重复发币为 0", repeat_coins, 0)
end

do
	-- 无尽领袖 HorseBoss 死亡先复活为 UltimateHorse2，再次死亡才换图
	local w = new_world({ process = "endless" })
	local god = w.god
	god.plane = 1
	god.wave = 100
	god:spawn_boss_for_plane()
	local boss = god.boss
	check("第一位面领袖 HorseBoss 9,000,000 韧", boss.kind == "HorseBoss" and boss.max_hp == 9000000)
	boss.hp = 0
	boss.state = "die"
	god:check_boss_death()
	check("HorseBoss 死亡后生成 UltimateHorse2 且仍在第一位面",
		god.boss and god.boss.kind == "UltimateHorse2" and god.plane == 1)
	god.boss.hp = 0
	god.boss.state = "die"
	god:check_boss_death()
	eq("UltimateHorse2 死亡后推进到第二位面", god.plane, 2)
end

do
	-- 两阶段存档：胜利先写币，拾取奖杯才写通关记录
	Save.reset()
	os.remove(TMP)
	Save.PATH = TMP
	local sh = Save.shooting()
	sh.godCoins = 2
	sh.totalClears = 19
	local w = new_world()
	local god = w.god
	god.wave = 100
	god.plane = 1
	local coins = god:finish("win")
	eq("胜利奖励 25 币", coins, 25)
	check("发币已落盘但通关记录未写", Save.god_coins() == 27
		and Save.shooting().totalClears == 19)
	Save.reset()
	Save.load()
	check("重启回读余额 27 且总通关仍 19", Save.god_coins() == 27
		and Save.shooting().totalClears == 19)
	check("拾取奖杯写入通关记录", w.god:claim_trophy() and Save.shooting().totalClears == 20
		and Save.shooting().difficultyClears.easy == 1 and Save.shooting().processClears.god == 1)
	check("20 胜解锁无尽，大帅可选", God.process_unlocked(Save.shooting(), "endless")
		and God.process_unlocked(Save.shooting(), "marshal"))
	-- 战败发币
	Save.reset()
	os.remove(TMP)
	Save.PATH = TMP
	local w2 = new_world()
	local g2 = w2.god
	g2.wave = 19
	g2.plane = 1
	local lose_coins = g2:finish("lose")
	check("战败第 19 波发 2 币并写盘", lose_coins == 2 and Save.god_coins() == 2
		and Save.shooting().totalClears == 0)
	Save.clear_progress()
	check("清进度重置诸神数据", Save.god_coins() == 0
		and Save.shooting().totalClears == 0
		and God.plant_unlocked(Save.shooting(), "Peashooter"))
end

-- 8.5) 战术组：硬化/全能/铁卫/交易/宝藏/试炼/超质变
print("[tactics-extra]")
do
	-- 硬化减伤与满阶反击豌豆
	local w = new_world()
	local god = w.god
	local p = w.plants[1]
	god.hardening = 1
	eq("硬化一阶减伤 20%", god:absorb_damage(p, 100, "zombie_damage"), 80)
	god.hardening = 2
	eq("硬化二阶减伤 40%", god:absorb_damage(p, 100, "zombie_damage"), 60)
	god.hardening = 3
	eq("硬化三阶减伤 60%", god:absorb_damage(p, 100, "zombie_damage"), 40)
	god.hardening = 4
	check("硬化满阶减伤 90%", math.abs(god:absorb_damage(p, 100, "zombie_damage") - 10) < 1e-9)
	check("满阶生命值降低发射最大生命值豌豆", #w.projectiles == 1
		and w.projectiles[1].dmg == 1500)
	check("硬化反击豌豆从植株所在格内发射", w.projectiles[1].y < p.y and w.projectiles[1].y > p.y - w.board.ch)
	god.just_defense = true
	check("正当防卫时减伤 99%", math.abs(god:absorb_damage(p, 100, "zombie_damage") - 1) < 1e-9)
	god.just_defense = false
	god.hardening = 0
end

do
	-- 全能 1-4 阶
	local w = new_world()
	local god = w.god
	god:apply_tactic(God.tactics_groups["全能"][1])
	check("全能一阶 +25 幸运 +10% 伤害 +1 刷新 复活 -10%", god.luck == 25
		and math.abs(god.add_damage - 0.10) < 1e-9 and god.refresh == 6 and god.standard_ms == 2700)
	god:apply_tactic(God.tactics_groups["全能"][4])
	local p = w.plants[1]
	check("全能满阶植物 +500% 生命/300% 伤害/200% 速度/暴击", p.max_hp == 9000
		and p.hp == 9000 and math.abs(god.add_damage - 3.10) < 1e-9
		and math.abs(god.add_speed - 2.0) < 1e-9
		and math.abs(p.god_speed_mult - 3.0) < 1e-9
		and god.crit_chance == 0.6 and god.crit_damage == 1.5)
	-- 暴击：rng 必中 -> 伤害 ×(1+150%)
	w.rng = function() return 1 end
	eq("幸运一击伤害 ×2.5", god:projectile_damage(p, Rules.plants.PeaShooter, 100, "pea"), 100 * 4.1 * 2.5)
end

do
	-- 铁卫：右四列增伤、三阶保护护盾、满阶回复
	local w = new_world()
	local god = w.god
	local p = w.plants[1]
	p.col = 10
	god:apply_tactic(God.tactics_groups["铁卫"][1])
	check("铁卫一阶右四列 +30%", math.abs(god:projectile_damage(p, Rules.plants.PeaShooter, 100, "pea") - 130) < 1e-6)
	god:apply_tactic(God.tactics_groups["铁卫"][2])
	check("铁卫二阶右四列 +100%", math.abs(god:projectile_damage(p, Rules.plants.PeaShooter, 100, "pea") - 200) < 1e-6)
	p.col = 5
	check("铁卫左六列不增伤", math.abs(god:projectile_damage(p, Rules.plants.PeaShooter, 100, "pea") - 100) < 1e-6)
	god:apply_tactic(God.tactics_groups["铁卫"][3])
	check("铁卫三阶立即获得双保护与 25000 护盾", god.crush_protect and god.explosion_protect
		and god.shield_total == 25000 and p.shield == 25000)
	god:apply_tactic(God.tactics_groups["铁卫"][4])
	p.col, p.row = 4, 3
	p.hp, p.max_hp = 1000, 1500
	p.shield, p.god_shield_max = 0, 25000
	local z = w:spawn_zombie("NormalZombie", 3)
	z.x = w.board.left + 3.5 * w.board.cw
	god:on_zombie_damage(w, z, 500, "pea", { god_plant = p, god_source = "PeaShooter" })
	check("铁卫满阶 3 格内造成伤害回复生命与护盾", p.hp == 1050 and p.shield == 50)
end

do
	-- 交易一阶：获得一次 500 幸运抽取，随后扣 25 幸运
	local w = new_world()
	local god = w.god
	w.rng = function() return 1 end
	god.luck = 40
	god.menu = { kind = "reward", options = {
		{ type = "tactic", entry = God.tactics_groups["交易"][1], quality = "gold",
			title = "幸运-交易", desc = "" },
	}, refresh = 5, can_refresh = true }
	god:choose(1)
	check("交易一阶立即打开额外抽取窗", god.menu ~= nil and god.menu.reason == "trade_bonus"
		and god.menu.refresh == 0 and god.menu.bonus.add_luck == 500 and god.menu.bonus.deduct == 25)
	eq("交易抽取前不扣幸运", god.luck, 40)
	god.menu = { kind = "reward", reason = "trade_bonus", options = {
		{ type = "other", key = "luck", title = "幸运", desc = "", quality = "default" },
	}, refresh = 0, can_refresh = false, bonus = { add_luck = 500, deduct = 25 } }
	god:choose(1)
	check("交易抽取后扣除 25 幸运", god.luck == 40 - 25 + 25 and god.menu == nil)
	-- 交易满阶：幸运 250、刷新 5、上限 x3
	god:apply_tactic(God.tactics_groups["交易"][4])
	check("交易满阶设置幸运/刷新/上限", god.trade and god.luck == 250
		and god.refresh == 5 and god.luck_cap == 900)
end

do
	-- 宝藏 1-3 阶：生成高倍僵尸波，清场后开幸运抽取；满阶幸运翻倍
	local w = new_world()
	local god = w.god
	w.rng = function() return 1 end
	god:apply_tactic(God.tactics_groups["宝藏"][1])
	check("宝藏一阶生成 2 倍血量速度僵尸波", god.treasure_wave ~= nil
		and #god.treasure_wave.zombies == 8
		and god.treasure_wave.zombies[1].god_speed_mult == 2
		and god.treasure_wave.zombies[1].max_hp == 270 * 2)
	local z = god.treasure_wave.zombies[1]
	eq("宝藏僵尸速度字段", z.god_speed_mult, 2)
	for _, zz in ipairs(god.treasure_wave.zombies) do
		zz.hp, zz.state = 0, "die"
	end
	w.god:update(0.1)
	check("宝藏清场后弹出 500 幸运抽取窗", god.menu ~= nil and god.menu.reason == "treasure"
		and god.menu.bonus.add_luck == 500 and god.menu.bonus.deduct == 0)
	god.menu = nil
	god.luck, god.luck_cap = -50, 300
	god:apply_tactic(God.tactics_groups["宝藏"][4])
	check("宝藏满阶负数取绝对值后翻倍", god.luck == 100 and god.luck_cap == 600)
end

do
	-- 试炼：不破不立/两极分化/傲慢/嫉妒
	local w = new_world()
	local god = w.god
	god:get_new_plant("WallNut")
	god.add_damage, god.add_speed = 0.40, 0.20
	god.wave = 1
	god:apply_trial(God.entry_by_id["Trials:Shooting_不破不立"])
	check("不破不立杀死全部植物并减半增幅", #w.plants == 0 and #god.pending == 2
		and math.abs(god.add_damage - 0.20) < 1e-9 and math.abs(god.add_speed - 0.10) < 1e-9
		and god.trial_break_wave == 21)
	god:start_wave(21)
	check("20 波后重复并改为增幅翻倍", math.abs(god.add_damage - 0.40) < 1e-9
		and math.abs(god.add_speed - 0.20) < 1e-9 and god.trial_break_wave == nil)
	god.menu = nil

	local w2 = new_world()
	local g2 = w2.god
	g2.luck = 10
	g2:apply_trial(God.entry_by_id["Trials:Shooting_两极分化"])
	eq("两极分化幸运低于 75 设为 75", g2.luck, 75)
	local function quality_with(roll)
		w2.rng = function() return roll end
		g2.quality = { drought = 0 }
		return g2:draw_quality()
	end
	eq("非保底白银降级木头", quality_with(700000), "wood")
	eq("非保底黄金降级木头", quality_with(900000), "wood")
	eq("非保底钻石升级棱彩", quality_with(995000), "iridescent")
	g2.quality = { drought = 0 }
	eq("保底钻石保持钻石", g2:draw_quality("diamond"), "diamond")

	local w3 = new_world()
	local g3 = w3.god
	g3.flags.trial_pride = true
	local plant = w3.plants[1]
	local zombie = w3:spawn_zombie("NormalZombie", 1)
	plant.row, zombie.row = 3, 2
	zombie.hp, zombie.max_hp = 270, 270
	eq("傲慢上方 +30%", g3:on_zombie_damage(w3, zombie, 100, "pea",
		{ god_plant = plant, god_source = "PeaShooter" }), 130)
	plant.row, zombie.row = 1, 2
	eq("傲慢下方 -30%", g3:on_zombie_damage(w3, zombie, 100, "pea",
		{ god_plant = plant, god_source = "PeaShooter" }), 70)
	g3.flags.trial_pride = false
	g3.flags.trial_envy = true
	plant.row, zombie.row = 1, 1
	zombie.hp, zombie.max_hp = 200, 270
	eq("嫉妒高血量 +30%", g3:on_zombie_damage(w3, zombie, 100, "pea",
		{ god_plant = plant, god_source = "PeaShooter" }), 130)
	zombie.hp = 100
	eq("嫉妒低血量 -30%", g3:on_zombie_damage(w3, zombie, 100, "pea",
		{ god_plant = plant, god_source = "PeaShooter" }), 70)
end

do
	-- 超质变：步步高升强制钻石且加成 x5；力量会给予希望；神秘大炮；腐化
	local w = new_world()
	local god = w.god
	w.rng = function() return 1 end
	god:apply_super({ key = "super_step" })
	check("步步高升开启", god.super_step)
	local prot = god:make_protection_option()
	eq("步步高升保护强制钻石并 ×5", prot.quality, "diamond")
	eq("步步高升保护护盾 125000", prot.shield, 125000)
	god.standard_ms = 3000
	god:create_plant("UltimateGatling", 1, 1)
	local rev = god:make_revive_option()
	eq("步步高升复活 1ms", (function() god:apply_revive(rev); return god.standard_ms end)(), 1)
	local pb = god:plant_buff_options()
	local dmg_opt
	for _, o in ipairs(pb) do if o.buff == "DamageBuff" then dmg_opt = o end end
	check("步步高升植物词条强制钻石且力量 ×25 倍率", dmg_opt and dmg_opt.quality == "diamond"
		and math.abs(dmg_opt.amount - 7.5) < 1e-9)

	local w2 = new_world()
	local g2 = w2.god
	g2:apply_super({ key = "super_hope" })
	local kinds = {}
	for _, p in ipairs(w2.plants) do kinds[p.kind] = true end
	check("力量会给予希望获得两株植物并给加农炮 600% 加成", g2.cannon_bonus
		and kinds.UltimateJalaNut and kinds.UltimateExplodeCannon)
	local cannon
	for _, p in ipairs(w2.plants) do if p.kind == "UltimateExplodeCannon" then cannon = p end end
	if cannon then
		eq("爆破加农炮伤害 ×7", g2:projectile_damage(cannon, Rules.plants.UltimateExplodeCannon, 100, "pea"), 700)
	else
		check("爆破加农炮已创建", false)
	end
	g2:apply_super({ key = "super_cannon" })
	local has_cannon = false
	for _, p in ipairs(w2.plants) do if p.kind == "UltimateCannon" then has_cannon = true end end
	check("神秘大炮生成加农炮", has_cannon)
	g2:apply_super({ key = "super_corrupt" })
	check("腐化标记", g2.corrupt and g2.flags.super_corrupt)
end

-- 8.6) 主动战术实体：木桩/烈阳/明月/天罚/光棱/裂空/战锤
print("[tactics-entities]")
do
	-- 木桩：生成、分摊、二阶比例、三阶数量、满阶追击、秒杀魅惑
	local w = new_world()
	local god = w.god
	w.rng = function() return 1 end
	god:apply_tactic(God.tactics_groups["木桩"][1])
	local stump = god.stumps[1]
	check("木桩一阶生成一个木桩僵尸", stump and stump.god_stump and stump.kind == "NormalZombie"
		and #w.zombies == 1 and stump.col == w.board.cols - 1)
	local z = w:spawn_zombie("NormalZombie", 1)
	z.x = w.board.left + 2 * w.board.cw
	z.hp, z.max_hp = 270, 270
	local z1 = w:spawn_zombie("NormalZombie", 2)
	z1.x = w.board.left + 2 * w.board.cw
	z1.hp, z1.max_hp = 1080, 1080
	w:god_damage_zombie(stump, 101, "pea")
	check("木桩一阶受击 101 分摊 30/30", z.hp == 240 and z1.hp == 1050,
		("z=%s z1=%s"):format(tostring(z.hp), tostring(z1.hp)))
	god:apply_tactic(God.tactics_groups["木桩"][2])
	z.hp, z1.hp = 270, 1080
	w:god_damage_zombie(stump, 101, "pea")
	check("木桩二阶受击 101 分摊 50/50", z.hp == 220 and z1.hp == 1030,
		("z=%s z1=%s"):format(tostring(z.hp), tostring(z1.hp)))
	god:apply_tactic(God.tactics_groups["木桩"][3])
	check("木桩三阶增加到两个", god.stumps[1] and god.stumps[2] and #god.stumps == 2)
	god:apply_tactic(God.tactics_groups["木桩"][4])
	z.hp, z1.hp = 270, 1080
	w:god_damage_zombie(god.stumps[1], 101, "pea")
	check("木桩满阶 101 分摊 50 并对最高血量追加 101", z.hp == 220 and z1.hp == 1080 - 151,
		("z=%s z1=%s"):format(tostring(z.hp), tostring(z1.hp)))
	-- 魅惑僵尸接触木桩被秒杀
	local charmed = w:spawn_zombie("NormalZombie", stump.row)
	charmed.charmed = true
	charmed.x, charmed.y = stump.x, stump.y
	god:update_tactics(0.01)
	check("木桩秒杀接触到的魅惑僵尸", charmed.hp <= 0 or charmed.state == "die")
end

do
	-- 烈阳：周期全场伤害、二阶间隔减半、三阶伤害翻倍、满阶流星
	local w = new_world()
	local god = w.god
	god:apply_tactic(God.tactics_groups["烈阳"][1])
	local z = w:spawn_zombie("NormalZombie", 1)
	z.hp, z.max_hp = 100000, 100000
	god.sun_reactor_timer = 0
	god:update_tactics(0.1)
	check("烈阳一阶周期伤害 800 并重置 4 秒", z.hp == 100000 - 800 and god.sun_reactor_timer == 4,
		("hp=%s timer=%s"):format(tostring(z.hp), tostring(god.sun_reactor_timer)))
	god:apply_tactic(God.tactics_groups["烈阳"][2])
	god.sun_reactor_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("烈阳二阶间隔减半为 2 秒", god.sun_reactor_timer == 2 and z.hp == 100000 - 800)
	god:apply_tactic(God.tactics_groups["烈阳"][3])
	god.sun_reactor_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("烈阳三阶伤害 1600", z.hp == 100000 - 1600)
	god:apply_tactic(God.tactics_groups["烈阳"][4])
	god.sun_reactor_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("烈阳满阶追加太阳神流星（双倍伤害）", z.hp == 100000 - 1600 - 3200)
end

do
	-- 明月：回复、三阶护盾、满阶月华秒杀与无敌
	local w = new_world()
	local god = w.god
	local p = w.plants[1]
	p.col, p.row = 3, 3
	p.hp = 100
	god:apply_tactic(God.tactics_groups["明月"][1])
	god.moon_reactor_timer = 0
	god:update_tactics(0.1)
	check("明月一阶回复 300", p.hp == 400)
	god:apply_tactic(God.tactics_groups["明月"][2])
	god.moon_reactor_timer = 0
	p.hp = 100
	god:update_tactics(0.1)
	check("明月二阶回复 1200 封顶", p.hp == 1300)
	god:apply_tactic(God.tactics_groups["明月"][3])
	god.moon_reactor_timer = 0
	god:update_tactics(0.1)
	check("明月三阶赋予 1000 护盾", god.shield_total == 1000 and p.shield == 1000)
	god:apply_tactic(God.tactics_groups["明月"][4])
	local z = w:spawn_zombie("NormalZombie", 3)
	z.x = w.board.left + 3.5 * w.board.cw
	z.hp, z.max_hp = 270, 270
	god.moon_reactor_timer = 0
	god:update_tactics(0.1)
	check("明月满阶月华秒杀 3x3 普通僵尸并使植物无敌", z.hp <= 0 and p.god_invincible_until
		and god:absorb_damage(p, 9999, "zombie_damage") == 0)
end

do
	-- 天罚：间歇闪电、满阶不间断
	local w = new_world()
	local god = w.god
	god:apply_tactic(God.tactics_groups["天罚"][1])
	local z = w:spawn_zombie("NormalZombie", 1)
	z.hp, z.max_hp = 100000, 100000
	god.thunder_timer = 0
	god:update_tactics(0.1)
	check("天罚一阶闪电命中 1000 并进入 1 秒间隔", z.hp == 100000 - 1000 and god.thunder_timer == 1)
	god:apply_tactic(God.tactics_groups["天罚"][3])
	god.thunder_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("天罚三阶频率翻倍为 0.5 秒", z.hp == 100000 - 1000 and god.thunder_timer == 0.5)
	god:apply_tactic(God.tactics_groups["天罚"][4])
	god.thunder_timer = 0
	z.hp = 100000
	for _ = 1, 3 do god:update_tactics(0.5) end
	check("天罚满阶不间断攻击", z.hp < 100000 - 1000, ("hp=%s"):format(tostring(z.hp)))
end

do
	-- 光棱：锁定最左、折射次数、满阶无限穿透
	local w = new_world()
	local god = w.god
	w.rng = function() return 1 end
	god:apply_tactic(God.tactics_groups["光棱"][1])
	local zs = {}
	for i = 1, 4 do
		local z = w:spawn_zombie("NormalZombie", 1)
		z.x = w.board.left + (i * 1.5) * w.board.cw
		z.hp, z.max_hp = 100000, 100000
		zs[i] = z
	end
	god.prism_timer = 0
	god:update_tactics(0.1)
	check("光棱一阶只命中最近最左僵尸 500", zs[1].hp == 100000 - 500 and zs[2].hp == 100000)
	god:apply_tactic(God.tactics_groups["光棱"][2])
	for _, z in ipairs(zs) do z.hp = 100000 end
	god.prism_timer = 0
	god:update_tactics(0.1)
	check("光棱二阶折射 +1 命中两个", zs[1].hp == 99500 and zs[2].hp == 99500 and zs[3].hp == 100000)
	god:apply_tactic(God.tactics_groups["光棱"][4])
	for _, z in ipairs(zs) do z.hp = 100000 end
	god.prism_timer = 0
	god:update_tactics(0.1)
	check("光棱满阶无限穿透并重复命中同一目标", zs[1].hp == 100000 - 1000 and zs[4].hp == 100000 - 500)
end

do
	-- 裂空：单体攻击、齐射所需攻击数 -1、满阶分裂
	local w = new_world()
	local god = w.god
	god:apply_tactic(God.tactics_groups["裂空"][1])
	local z = w:spawn_zombie("NormalZombie", 1)
	z.x = w.board.left + 3 * w.board.cw
	z.hp, z.max_hp = 100000, 100000
	god.mecha_timer = 0
	god:update_tactics(0.1)
	check("裂空一阶攻击 300 并计时 1 秒", z.hp == 100000 - 300 and god.mecha_attacks == 1
		and god.mecha_timer == 1.0)
	god:apply_tactic(God.tactics_groups["裂空"][2])
	god.mecha_attacks = 3
	god.mecha_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("裂空二阶第 4 次攻击触发齐射", z.hp < 100000 - 300 - 500)
	god:apply_tactic(God.tactics_groups["裂空"][3])
	god.mecha_attacks = 3
	god.mecha_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("裂空三阶攻击间隔降低", god.mecha_timer == 0.6)
	god:apply_tactic(God.tactics_groups["裂空"][4])
	god.mecha_attacks = 3
	god.mecha_timer = 0
	z.hp = 100000
	god:update_tactics(0.1)
	check("裂空满阶齐射子弹持续分裂", z.hp < 100000 - 300 - 500 - 300)
end

do
	-- 战锤：冷却/范围/伤害/满阶原地大锤
	local w = new_world()
	local god = w.god
	eq("未获得战锤冷却 60 秒", god:hammer_cooldown(), 60)
	god:apply_tactic(God.tactics_groups["战锤"][1])
	check("战锤一阶冷却 3 秒且伤害降低", god:hammer_cooldown() == 3 and god:hammer_damage(1000) == 500)
	god:apply_tactic(God.tactics_groups["战锤"][2])
	eq("战锤二阶范围大幅增加", god:hammer_radius(), 1.25)
	god:apply_tactic(God.tactics_groups["战锤"][3])
	eq("战锤三阶冷却进一步降至 1.5 秒", god:hammer_cooldown(), 1.5)
	god:apply_tactic(God.tactics_groups["战锤"][4])
	god:on_hammer_hit(w.board.left + 3 * w.board.cw, w.board:row_bottom(3))
	eq("战锤满阶命中生成大锤区域", #god.hammer_zones, 1)
	local z = w:spawn_zombie("NormalZombie", 3)
	z.x = w.board.left + 3 * w.board.cw
	z.y = w.board:row_bottom(3)
	z.hp, z.max_hp = 100000, 100000
	god:update_tactics(0.1)
	check("大锤持续伤害 500", z.hp == 100000 - 500, ("hp=%s"):format(tostring(z.hp)))
end

-- 9) Host 命令路径与暂停窗输入
do
	local w = new_world()
	local god = w.god
	god.wave = 4
	god.menu = { kind = "reward", options = { { type = "other", key = "luck",
		title = "幸运", desc = "", quality = "default" } }, refresh = 5, can_refresh = true }
	local before = god.luck
	Host.apply_cmd(w, { k = "god_choose", index = 1 })
	check("Host god_choose 生效", god.menu == nil and god.luck == before + 25)
end

-- 10) 出怪池名称、有限进程 HorseBoss 复活、交易刷新重算与超质变植物数值
print("[pool-and-extra]")
do
	local w = new_world()
	local god = w.god
	god.map_id = 0
	local roster = god:wave_roster(10)
	local kinds = {}
	for _, kind in ipairs(roster or {}) do kinds[kind] = true end
	check("编队名单使用门/报纸/撑杆正确 id 且不含旧名", kinds.DoorZombie and kinds.PaperZombie
		and kinds.PolevaulterZombie and not kinds.ScreenDoorZombie
		and not kinds.NewspaperZombie and not kinds.PoleVaultingZombie)
end

do
	local w = new_world({ process = "god" })
	local god = w.god
	god.plane = 1
	god.wave = 100
	god:spawn_boss_for_plane()
	local boss = god.boss
	check("有限进程白天领袖为 HorseBoss", boss and boss.kind == "HorseBoss")
	boss.hp = 0
	boss.state = "die"
	god:check_boss_death()
	check("有限进程 HorseBoss 死亡也先复活为 UltimateHorse2", god.boss
		and god.boss.kind == "UltimateHorse2" and god.plane == 1 and not god.finished)
	god.boss.hp = 0
	god.boss.state = "die"
	god:check_boss_death()
	check("UltimateHorse2 死亡后有限进程判胜", god.finished and god.finish_reason == "win")
end

do
	local w = new_world()
	local god = w.god
	god.trade = true
	god.luck = 275
	god.luck_cap = 900
	w.rng = function() return 1 end
	god:open_reward("normal")
	eq("交易开窗预算 round(275/50)-1", god.menu.refresh, 5)
	god:refresh_menu()
	check("交易刷新按刷新后幸运重算预算（225→3）", god.luck == 225 and god.menu.refresh == 3)
	god.menu = nil
end

do
	local st1 = God.plant_stat("UltimateJalaNut")
	local st2 = God.plant_stat("UltimateExplodeCannon")
	local st3 = God.plant_stat("UltimateCannon")
	check("超质变植物进入诸神数值表", st1 and st1.hp == 4000 and st2 and st2.dmg == 3600
		and st3 and st3.dmg == 1800)
	check("究极火焰帝果按反伤坚果墙分派而非一次性植物",
		Rules.plants.UltimateJalaNut and Rules.plants.UltimateJalaNut.archetype == "wall")
	local w = new_world()
	local god = w.god
	god:grant_super_plant("UltimateJalaNut")
	local def = Rules.plants.UltimateJalaNut
	check("超质变植物可落地并带规则数值", def and def.hp == 4000
		and god:has_live_plant("UltimateJalaNut") ~= nil)
	local assets = God.assets(God.plan({ difficulty = "easy", process = "god" }))
	local has, zhas = {}, {}
	for _, k in ipairs(assets.usePlant) do has[k] = true end
	for _, k in ipairs(assets.zombiesToAppear) do zhas[k] = true end
	check("预载含三株超质变植物并含正确僵尸名", has.UltimateJalaNut
		and has.UltimateExplodeCannon and has.UltimateCannon and zhas.DoorZombie
		and zhas.PaperZombie and zhas.PolevaulterZombie and not zhas.ScreenDoorZombie)
	check("预载包含 4.1 编队专属僵尸", zhas.ArmedGargantuar and zhas.Kirov_a
		and zhas.ElephantZombie_c and zhas.BlackTrain and zhas.UltimateGoldGargantuar)
end

do
	-- 超质变：腐化（每次受伤后此后伤害 +5%）与力量会给予希望（每 8 发爆破陨石）
	local w = new_world()
	local god = w.god
	god.corrupt = true
	local z = w:spawn_zombie("NormalZombie", 1)
	z.hp, z.max_hp = 100000, 100000
	w:god_damage_zombie(z, 1000, "test")
	w:god_damage_zombie(z, 1000, "test")
	w:god_damage_zombie(z, 1000, "test")
	check("腐化逐次叠加 5% 受伤加成", z.hp == 100000 - 1000 - 1050 - 1100
		and z.god_corrupt == 3, ("hp=%s stacks=%s"):format(tostring(z.hp), tostring(z.god_corrupt)))

	local w2 = new_world()
	local g2 = w2.god
	g2:apply_super(God.entry_by_id["SuperUpgrade:超质变：力量会给予希望:0"] and { key = "super_hope" })
	local plant = g2:has_live_plant("UltimateExplodeCannon")
	check("力量会给予希望授予两株植物", plant ~= nil and g2:has_live_plant("UltimateJalaNut") ~= nil)
	local z2 = w2:spawn_zombie("NormalZombie", 1)
	z2.hp, z2.max_hp = 1000000, 1000000
	local def = Rules.plants.UltimateExplodeCannon
	for _ = 1, 7 do w2:fire_projectile(plant, def, 1) end
	check("前 7 发不触发爆破陨石", z2.hp == 1000000 and g2.cannon_shots == 7)
	w2:fire_projectile(plant, def, 1)
	check("第 8 发触发爆破陨石打击全场", z2.hp == 1000000 - 3600 * 7 * 8
		and g2.cannon_shots == 8, ("hp=%s"):format(tostring(z2.hp)))
end

do
	-- 4.1 编队出怪：按地图取当前波次档位名单
	local w = new_world()
	local god = w.god
	god.map_id = 43
	local r1 = god:wave_roster(1)
	local r10 = god:wave_roster(10)
	local r99 = god:wave_roster(99)
	check("编队出怪按 5 波档位取名单", r1 and #r1 == 1 and r1[1] == "NormalZombie"
		and r10 and table.concat(r10, ","):find("LadderZombie", 1, true) ~= nil
		and r99 and #r99 > #r10)
	local allowed = {}
	for _, kind in ipairs(r10 or {}) do allowed[kind] = true end
	local spawned = {}
	local orig = w.spawn_zombie
	w.spawn_zombie = function(self, kind, row)
		spawned[#spawned + 1] = kind
		return orig(self, kind, row)
	end
	god:spawn_random_wave(10)
	local bad
	for _, kind in ipairs(spawned) do if not allowed[kind] then bad = kind end end
	check("第 10 波只出机械编队名单内的僵尸", #spawned > 0 and not bad,
		("spawned=%s bad=%s"):format(table.concat(spawned, ","), tostring(bad)))
end

os.remove(TMP)
print(("\\n%d checks, %d failed"):format(failures, failures))
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print("GOD OK")
