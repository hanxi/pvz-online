-- 机制覆盖率门禁：每株植物/每只僵尸都必须有明确归属，新增实体不能静默落回兜底。
--
-- 用法：build/bin/lua tools/audit_mechanics.lua
-- 通过时打印族计数与白名单摘要；有未覆盖项时打印清单并以非零码退出。
package.path = "./?.lua;" .. package.path

local Units = require "src.battle.units"
local Traits = require "src.battle.traits"

if not Units.rebuild() then
	io.stderr:write("缺 gen/data/units.lua：先跑 make data\n")
	os.exit(1)
end

-- tag 已有消费方：units 投影成 def 字段，world 按字段结算。
local PLANT_TAGS = {
	["输出"] = true, ["爆发"] = true, ["控制"] = true, ["防御"] = true,
	["守护"] = true, ["磁力"] = true, ["亡语"] = true, ["魅惑"] = true,
	["载具"] = true, ["防空"] = true, ["大招"] = true, ["战吼"] = true,
	["反伤"] = true, ["召唤"] = true, ["治疗"] = true,
}

-- 明确不消费的 tag：只作为图鉴/关卡筛选字段，或在别的字段里已经表达。
-- 新增白名单必须写清原因，避免把「还没做」当成「不用做」。
local PLANT_NOOP = {
	["生产"] = "produceInterval 已投影成 producer，tag 只用于图鉴筛选",
	["辅助"] = "support 定位，实际行为由同实体的 effect/projectile 字段决定",
	["阻碍"] = "阻挡定位，结算走 hp 与格子拦截，没有独立 debuff",
	["光照"] = "雾/光照系统未接入，路灯类按普通植物结算",
	["光照等级"] = "图鉴数值字段，同上",
	["塔防"] = "塔防变体，战斗数值与普通实体相同",
	["磁力系统"] = "图鉴分组，实际吸附由「磁力」tag 消费",
	["变身"] = "模仿/礼物类变身逻辑未实现（P2）",
	["储存"] = "产出储存的图鉴字段，生产仍按 produce 结算",
	["防护"] = "保护伞对投掷/蹦极的拦截未接入，先按普通墙结算",
	["单体"] = "目标范围描述，已由 effect/projectile 表达",
	["削弱"] = "减益文案未数值化，按普通伤害结算",
	["破甲"] = "破甲未数值化，按普通伤害结算",
	["爆发/控制"] = "复合文案 tag，实际效果由 effect 字段决定",
	["群体"] = "诸神图鉴植物的范围描述，实际行为由 archetype/effect 决定",
}

local ZOMBIE_TAGS = {
	["植物僵尸"] = true, ["冲刺"] = true, ["铁器僵尸"] = true,
	["召唤"] = true, ["亡语"] = true, ["暴怒"] = true, ["沉默"] = true,
	["樱桃爆炸"] = true, ["玩偶匣爆炸"] = true,
}

local ZOMBIE_NOOP = {
	["动物僵尸"] = "动物单位按普通僵尸行走/啃咬，没有额外行为",
	["干扰"] = "干扰文案未数值化，按普通僵尸结算",
	-- 诸神编队僵尸从图鉴带入的伤害类型标签，只描述伤害归类；
	-- 运行时统一按普通爆炸/物理伤害结算，没有独立分派。
	["玩偶匣爆炸伤害"] = "伤害类型描述，基洛夫投弹按普通炸弹伤害结算",
	["物理爆炸"] = "伤害类型描述，当前按普通爆炸伤害结算",
	["物理伤害"] = "伤害类型描述，当前按普通物理伤害结算",
}

local ARCHETYPES = {
	shooter = true, instant = true, producer = true,
	wall = true, support = true, platform = true,
}

local world_file = assert(io.open("src/battle/world.lua", "rb"))
local world_src = world_file:read("a")
world_file:close()

local function dispatched(token)
	return world_src:find(token, 1, true) ~= nil
end

local failures = {}
local function fail(fmt, ...)
	failures[#failures + 1] = string.format(fmt, ...)
end

local function bump(counter, key)
	counter[key] = (counter[key] or 0) + 1
end

local arch_count = {}
local effect_count = {}
local projectile_count = {}
local plant_tag_count = {}
local zombie_tag_count = {}
local instant_total, instant_explicit = 0, 0
local plant_total, zombie_total = 0, 0

for id, def in pairs(Units.plants) do
	plant_total = plant_total + 1
	local arch = def.archetype
	bump(arch_count, arch or "?")

	if not ARCHETYPES[arch] then
		fail("植物 %s 的 archetype 未知：%s", id, tostring(arch))
	end

	if arch == "shooter" then
		local proj = def.projectile
		if not proj then
			fail("射手 %s 没有 projectile", id)
		else
			bump(projectile_count, proj)
		end
	elseif arch == "instant" then
		instant_total = instant_total + 1
		local effect = Traits.explicit_effect_of(id, def)
		if not effect then
			fail("一次性植物 %s 未显式分类，会落回 bomb 兜底", id)
		else
			instant_explicit = instant_explicit + 1
			bump(effect_count, effect)
		end
	elseif arch ~= "producer" and arch ~= "wall" and arch ~= "support"
		and arch ~= "platform" then
		fail("植物 %s 没有可用归属：%s", id, tostring(arch))
	end

	for _, tag in ipairs(def.tags or {}) do
		bump(plant_tag_count, tag)
		if not PLANT_TAGS[tag] and not PLANT_NOOP[tag] then
			fail("植物 tag 未消费：%s（%s）", tag, id)
		end
	end
end

for id, def in pairs(Units.zombies) do
	zombie_total = zombie_total + 1
	for _, tag in ipairs(def.tags or {}) do
		bump(zombie_tag_count, tag)
		if not ZOMBIE_TAGS[tag] and not ZOMBIE_NOOP[tag] then
			fail("僵尸 tag 未消费：%s（%s）", tag, id)
		end
	end
end

-- 每个效果族/弹道族都要在 world 里有分派分支；否则分类表写了也白写。
for effect in pairs(effect_count) do
	if effect ~= "bomb" and not dispatched('effect == "' .. effect .. '"') then
		fail("world 缺少 effect 分派：%s", effect)
	end
end
if effect_count.bomb and not dispatched('effect == "bomb"') then
	fail("world 缺少 effect 分派：bomb")
end

for projectile in pairs(projectile_count) do
	if projectile == "pea" then
		-- 默认直线弹，fire_projectile 的 else 分支。
	elseif projectile == "spike" then
		if not dispatched("def.spike") then
			fail("world 缺少 spike 分派")
		end
	elseif not dispatched('proj == "' .. projectile .. '"') then
		fail("world 缺少 projectile 分派：%s", projectile)
	end
end

for _, extra in ipairs({ "freeze", "charm", "sun" }) do
	local used = false
	for _, list in pairs(Traits.EXTRA) do
		for _, value in ipairs(list) do
			if value == extra then
				used = true
			end
		end
	end
	if used and not dispatched('extra == "' .. extra .. '"') then
		fail("world 缺少 extra 分派：%s", extra)
	end
end

-- 输出族计数，便于看分类漂移。
local function sorted_keys(counter)
	local keys = {}
	for key in pairs(counter) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	return keys
end

local function print_counter(label, counter)
	local parts = {}
	for _, key in ipairs(sorted_keys(counter)) do
		parts[#parts + 1] = string.format("%s=%d", key, counter[key])
	end
	print(("%s（%d）：%s"):format(label, #parts, table.concat(parts, " ")))
end

print(("植物 %d 株，僵尸 %d 只"):format(plant_total, zombie_total))
print_counter("archetype", arch_count)
print(("一次性显式分类：%d/%d"):format(instant_explicit, instant_total))
print_counter("effect", effect_count)
print_counter("projectile", projectile_count)

local noop_plants = 0
for _ in pairs(PLANT_NOOP) do
	noop_plants = noop_plants + 1
end
local noop_zombies = 0
for _ in pairs(ZOMBIE_NOOP) do
	noop_zombies = noop_zombies + 1
end
print(("tag：植物 %d 种（白名单 %d）、僵尸 %d 种（白名单 %d）"):format(
	#sorted_keys(plant_tag_count), noop_plants,
	#sorted_keys(zombie_tag_count), noop_zombies))
print(("world 分派：effect %d 族、projectile %d 族、extra 3 族"):format(
	#sorted_keys(effect_count), #sorted_keys(projectile_count)))

if #failures > 0 then
	for _, message in ipairs(failures) do
		io.stderr:write("FAIL " .. message .. "\n")
	end
	io.stderr:write(("FAILED: %d\n"):format(#failures))
	os.exit(1)
end
print("MECHANICS OK")
