-- 实体机制分类层：把 gen/data 的 id/tags/kinds 投影成结构化行为字段。
--
-- 为什么单独一层：
--   * wiki 的 mechanics/damageArea/targetRange 是 prose，无法直接当数值；
--   * 一次性植物（78 株）和融合弹道必须能「分类覆盖」，否则 world 只能按名字特判；
--   * 审计门禁（tools/audit_mechanics.lua）要求每株植物/每只僵尸都有明确归属，
--     新增实体如果没进表会直接失败，而不是静默落回矩形爆炸。
--
-- 口径：同族融合体共用基线，少量复合体用 extra 追加第二效果。分类结果只描述
-- 「行为族」，具体伤害/范围/冷却仍取客户端数值（cost/dmg/interval/hp）。
local M = {}

-- 一次性植物的主效果。键是生成物里的实体 id；新增实体必须补表或命中下方模式。
-- 这里刻意全量列出，避免模式顺序变化后把 CherryJalapeno 判成 bomb 之类的漂移。
local EFFECT = {
	-- 吞噬
	Chomper = "chew", CherryChomper = "chew", ChomperSquash = "chew",
	DeathChomper = "chew", DoomChomper = "chew", LanternChomper = "chew",
	NutChomper = "chew", PotatoChomper = "chew", PuffChomper = "chew",
	SeaChomper = "chew", SunChomper = "chew", SuperChomper = "chew",
	-- 跳砸
	Squash = "squash", CherrySquash = "squash", DoomSquash = "squash",
	HypnoSquash = "squash", IceSquash = "squash", IronSquash = "squash",
	JalaSquash = "squash", PeaSquash = "squash", PotatoSquashBody = "squash",
	Squalour = "squash", SquashBlover = "squash", Squashkelp = "squash",
	StarSquash = "squash", SunSquash = "squash",
	-- 地雷
	PotatoMine = "mine", CherryMine = "mine", DeathMine = "mine",
	HypnoMine = "mine", IceMine = "mine", JalaMine = "mine",
	KelpMine_land = "mine", KelpMine_water = "mine",
	SeaMine_land = "mine", SeaMine_water = "mine",
	TorchMine = "mine", Tower_sunmine = "mine", TreasureMine = "mine",
	PotatoNut = "mine", PotatoPumpkin = "mine", UltimatePotatoNut = "mine",
	-- 拉下水
	Tanglekelp = "pull", DoomKelp = "pull", Jalakelp = "pull",
	KelpPuff = "pull", KelpTorch = "pull",
	-- 整行 / 全场 / 矩形爆炸
	Jalapeno = "row", CherryJalapeno = "row", DoomJalapeno = "row",
	HypnoJalapeno = "row", ObsidianJalapeno = "row", PuffJalapeno = "row",
	SunJalapeno = "row", JalaStar = "row",
	DoomShroom = "global", DoomBlover = "global", DoomCherry = "global",
	DoomSeaShroom = "global", DoomStar = "global", HypnoDoom = "global",
	JackboxDoom = "global", PortalDoom = "global", PotatoDoom = "global",
	PuffDoom = "global", IceDoom = "global",
	CherryBomb = "bomb", CherryPuff = "bomb", CabbageNut = "bomb",
	MelonNut = "bomb", UltimatePortalNut = "bomb", LotusSpruce = "bomb",
	-- 冻结 / 魅惑 / 产阳光
	IceShroom = "freeze", SmallIceShroom = "freeze",
	StarHypno = "charm", HypnoShroom = "charm",
	SunBomb = "sun", SuperSunNut = "sun", UltimateSunNut = "sun",
}

-- 复合体追加效果：主效果结算完再补一次（冻结/魅惑/产阳光）。
local EXTRA = {
	IceDoom = { "freeze" }, IceHypno = { "freeze" }, IceSquash = { "freeze" },
	IceMine = { "freeze" },
	HypnoDoom = { "charm" }, HypnoJalapeno = { "charm" }, HypnoMine = { "charm" },
	HypnoSquash = { "charm" },
	SunChomper = { "sun" }, SunJalapeno = { "sun" },
	SunSquash = { "sun" }, Tower_sunmine = { "sun" }, TreasureMine = { "sun" },
}

local EFFECTS = {}
for _, v in pairs(EFFECT) do
	EFFECTS[v] = true
end
EFFECTS.wake = true

-- 弹道族：只有 shooter 会用到。miss 时默认 pea，snow 由名字/标签判定。
local PROJECTILE = {
	CobCannon = "cannon", IceCannon = "cannon", FireCannon = "cannon",
	MelonCannon = "cannon", CabbageCannon = "cannon",
	UltimateCannon = "cannon", UltimateMelonCannon = "cannon",
	UltimateCabbageCannon = "cannon",
	Cabbagepult = "lob", Melonpult = "lob", Kernelpult = "lob",
	Cornpult = "lob", WinterMelon = "lob",
	FumeShroom = "fume", GloomShroom = "fume",
	ThreePeater = "multi", Threekelp = "multi", AllPeater = "multi", MultiPeater = "multi",
	SplitPea = "split", CherrySplit = "split",
	StarFruit = "star", LanternStar = "star", SuperStar = "star",
	IFVStar = "star", SwordStar = "star", AbyssSwordStar = "star",
	CattailPlant = "homing",
	Spikeweed = "spike", SpikeRock = "spike", Caltrop = "spike",
}

local PROJECTILES = {}
for _, v in pairs(PROJECTILE) do
	PROJECTILES[v] = true
end

local NOCTURNAL_WORDS = { "shroom", "蘑菇", "菇" }
local SNOW_WORDS = { "snow", "ice", "frozen", "寒", "冰", "雪" }

local function lower(s)
	return type(s) == "string" and string.lower(s) or ""
end

local function has_tag(tags, want)
	for _, t in ipairs(tags or {}) do
		if t == want then
			return true
		end
	end
	return false
end

local function haystack(p)
	local parts = { lower(p.id), lower(p.name), lower(p.en) }
	for _, t in ipairs(p.tags or {}) do
		parts[#parts + 1] = lower(t)
	end
	for _, t in ipairs(p.categories or {}) do
		parts[#parts + 1] = lower(t)
	end
	for _, t in ipairs(p.kinds or {}) do
		parts[#parts + 1] = lower(t)
	end
	return table.concat(parts, " ")
end

local function contains(hay, word)
	return string.find(hay, word, 1, true) ~= nil
end

-- 显式效果：表或 id 模式命中才算。审计用它要求每株 instant 都有明确归属。
function M.explicit_effect_of(id, p)
	if EFFECT[id] then
		return EFFECT[id]
	end
	local s = lower(id)
	if contains(s, "chomper") then
		return "chew"
	elseif contains(s, "squash") then
		return "squash"
	elseif contains(s, "mine") then
		return "mine"
	elseif contains(s, "kelp") then
		return "pull"
	elseif contains(s, "jalapeno") or contains(s, "jala") then
		return "row"
	elseif contains(s, "doom") then
		return "global"
	elseif contains(s, "cherry") then
		return "bomb"
	elseif contains(s, "hypno") then
		return "charm"
	elseif contains(s, "sun") then
		return "sun"
	elseif contains(s, "ice") then
		return "freeze"
	end
	return nil
end

-- 主效果：显式分类优先；剩余 instant 走 bomb 兜底，保证旧存档/缺数据仍能跑。
function M.effect_of(id, p)
	local effect = M.explicit_effect_of(id, p)
	if effect then
		return effect
	end
	if p and p.archetype == "instant" then
		return "bomb"
	end
	return nil
end

function M.extra_of(id)
	return EXTRA[id]
end

-- 弹道族：显式表优先，其次按 id/标签模式。非射手返回 nil。
function M.projectile_of(id, p)
	local arch = p and p.archetype
	if arch ~= "shooter" then
		return nil
	end
	if PROJECTILE[id] then
		return PROJECTILE[id]
	end
	local s = lower(id)
	local hay = haystack(p or {})
	if contains(s, "cannon") then
		return "cannon"
	elseif contains(hay, "pult") or contains(s, "melon") or contains(s, "cabbage")
		or contains(s, "kernel") or contains(s, "corn") or contains(s, "butter") then
		return "lob"
	elseif contains(hay, "fume") or contains(s, "gloom") then
		return "fume"
	elseif contains(s, "threepeater") or contains(s, "threep") or contains(s, "multipeater")
		or contains(s, "allpeater") then
		return "multi"
	elseif contains(s, "splitpea") then
		return "split"
	elseif contains(s, "star") then
		return "star"
	elseif contains(s, "cattail") then
		return "homing"
	elseif contains(s, "spike") or contains(s, "caltrop") then
		return "spike"
	end
	-- 默认直线弹：雪系走 snow，其余 pea。
	for _, w in ipairs(SNOW_WORDS) do
		if contains(hay, w) then
			return "snow"
		end
	end
	return "pea"
end

-- 夜间植物：白天睡觉，咖啡豆唤醒。
function M.nocturnal(id, p)
	local hay = lower(id) .. " " .. lower(p and p.name) .. " " .. lower(p and p.en)
	for _, w in ipairs(NOCTURNAL_WORDS) do
		if contains(hay, w) then
			return true
		end
	end
	return false
end

-- 两格植物：加农炮家族占锚点 + 相邻格（原版玉米加农炮）。
function M.span(id)
	return string.find(lower(id), "cannon", 1, true) and 2 or 1
end

-- 雪橇车/冰车：沿路铺冰道，自己踩在冰道上提速。
local ICE_RIDER = { DriverZombie = true, SuperDriver = true }
function M.ice_rider(id)
	return ICE_RIDER[id] == true
end

-- 附加标记：给 world 用，避免它到处解析 tag。
function M.air_target(p)
	return has_tag(p and p.tags, "防空")
end

function M.control(p)
	return has_tag(p and p.tags, "控制")
end

function M.metal(p)
	return has_tag(p and p.tags, "铁器僵尸")
end

function M.silence(p)
	return has_tag(p and p.tags, "沉默")
end

function M.rage(p)
	return has_tag(p and p.tags, "暴怒")
end

function M.jackbox(p)
	return has_tag(p and p.tags, "玩偶匣爆炸")
end

function M.cherry_bomb(p)
	return has_tag(p and p.tags, "樱桃爆炸")
end

function M.summoner(p)
	return has_tag(p and p.tags, "召唤")
end

function M.deathrattle(p)
	return has_tag(p and p.tags, "亡语")
end

M.EFFECT = EFFECT
M.EXTRA = EXTRA
M.EFFECTS = EFFECTS
M.PROJECTILE = PROJECTILE
M.PROJECTILES = PROJECTILES

return M
