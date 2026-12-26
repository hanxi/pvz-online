-- 复用原有弹种、命中数量和物理参数。主题只改变贴图和绘制姿态。
local M = {}
local shot_prefix = "fx_clay_shots_"
local hit_prefix = "fx_clay_hits_"
local gear_prefix = "fx_clay_equipment_"

local function copy(source)
	local result = {}
	for k, v in pairs(source) do result[k] = v end
	return result
end

function M.new(base)
	local art = copy(base)
	art.clay = true
	art.projectiles = copy(base.projectiles)
	for _, kind in ipairs { "cabbage", "kernel", "butter", "basketball", "cherry_basketball",
		"melon", "winter_melon", "cannon", "gold_cabbage", "gold_bomb", "star", "cactus",
		"firepea", "cherry", "iron", "spore" } do
		art.projectiles[kind] = shot_prefix .. kind
	end
	art.equipment = {}
	for _, kind in ipairs { "machine", "bucket", "helmet", "ladder", "door", "jackbox", "pickaxe",
		"portal_heart", "target", "fertilizer", "trident", "bomb" } do
		art.equipment[kind] = gear_prefix .. kind
	end
	art.rolling = { fire = gear_prefix .. "fire", ice = gear_prefix .. "ice" }
	art.poles = {}
	for i, piece in ipairs(base.poles) do
		art.poles[i] = { art = gear_prefix .. "pole" .. i, dx = piece.dx }
	end
	art.effects = copy(base.effects)
	for _, kind in ipairs { "explode", "muzzle" } do
		art.effects[kind] = {}
		for i = 1, 4 do art.effects[kind][i] = hit_prefix .. kind .. i end
	end
	for _, kind in ipairs { "freeze", "chomp", "charm", "splash", "flash", "spike", "spore", "dust" } do
		art.effects[kind] = {}
		for i = 1, 4 do art.effects[kind][i] = "fx_clay_burst_" .. kind .. i end
	end
	art.effects.coffee = {}
	for i = 1, 4 do art.effects.coffee[i] = "fx_clay_coffee_" .. i end
	art.bursts = copy(base.bursts)
	local function burst(kind, family, ...)
		local cfg = copy(base.bursts[family])
		cfg.art = {}
		for i, name in ipairs { ... } do cfg.art[i] = hit_prefix .. name end
		art.bursts[kind] = cfg
	end
	burst("cabbage", "pea", "leaf")
	burst("gold_cabbage", "pea", "spark")
	burst("melon", "melon", "slice")
	burst("winter_melon", "melon", "crystal")
	burst("kernel", "kernel", "grain")
	burst("butter", "star", "drop")
	burst("star", "star", "spark")
	burst("cherry", "pea", "pulp")
	burst("cherry_splat", "cherry_splat", "pulp")
	burst("cherry_basketball", "pea", "pulp")
	burst("basketball", "pea", "ember")
	burst("firepea", "pea", "ember")
	burst("fire_splat", "fire_splat", "ember")
	return art
end

local diameter = {
	cannon = 66, melon = 48, winter_melon = 48, cabbage = 38, gold_cabbage = 40, gold_bomb = 44,
	basketball = 38, cherry_basketball = 40, butter = 32, star = 34, cherry = 32, firepea = 38,
}

local spores = { SmallPuff = true, ScaredyShroom = true, SeaShroom = true }

function M.spore_source(kind)
	return spores[kind]
end

-- 喷击在同一逻辑帧结算。各段仅错开少量显示时间，射程由战斗事件提供。
function M.fume(scene, ev, aoe)
	local b = scene.board
	local span = math.max(0, math.min(b.right, ev.fume_end) - ev.x)
	local count = math.max(1, math.ceil(span / (0.63 * b.cw)))
	local radius = aoe and 1 or 0
	for row = math.max(1, ev.row - radius), math.min(b.rows, ev.row + radius) do
		local y = ev.y + b:row_bottom(row) - b:row_bottom(ev.row)
		for i = 0, count do
			local u = i / count
			local kind = ev.kind == "IceFumeShroom" and i % 2 == 1 and "freeze" or "spore"
			local scale = (0.78 + 0.48 * u) * (row == ev.row and 1 or 0.72)
			scene:spawn_fx(kind, ev.x + span * u, y, scale, 0.27, row, u * 0.13)
		end
	end
end

-- 地面位置和烟团同步移动，避免竖屏把相邻行误解为腾空高度。
function M.expand(e, board)
	local u = math.min(1, e.t / e.life)
	local r = 0.35 + 0.75 * u * (2 - u)
	e.x = e.radial.x + e.radial.dx * r
	e.ground_y = e.radial.y + e.radial.dy * r
	e.y = board:screen_y(e.x, e.ground_y - board.ch * 0.42)
end

function M.gloom(scene, ev)
	local b = scene.board
	for dr = -1, 1 do
		for dc = -1, 1 do
			local row, x = ev.row + dr, ev.x + dc * b.cw
			if (dr ~= 0 or dc ~= 0) and row >= 1 and row <= b.rows and x >= b.left and x <= b.right then
				local norm = math.sqrt(dr * dr + dc * dc)
				local e = { kind = "spore", life = 0.25, t = 0, scale = 0.92,
					radial = { x = ev.x, y = ev.y, dx = dc * b.cw / norm, dy = dr * b.ch / norm } }
				M.expand(e, b)
				scene.fx[#scene.fx + 1] = e
			end
		end
	end
end

function M.projectile(art, shot, portrait)
	local kind = shot.kind
	local size = kind == "zpea" and 30 or 26
	if art.clay and not shot.art then
		if shot.winter_melon then kind = "winter_melon"
		elseif shot.iron_pea then kind = "iron"
		elseif kind == "pea" and spores[shot.god_source] then kind = "spore" end
		size = diameter[kind] or size
		local angle = 0
		if kind == "cannon" then
			-- 炮弹沿屏幕高度升降，竖屏也保持朝天发射、朝地落下。
			angle = (shot.cannon_ascent_steps or 0) > 0 and -math.pi / 2 or math.pi / 2
		elseif kind == "cactus" or kind == "firepea" then
			angle = (shot.dir == -1 and math.pi or 0) - (portrait and math.pi / 2 or 0)
		elseif kind == "star" or kind == "basketball" or kind == "melon" or kind == "winter_melon" then
			angle = shot.x / (size * 0.5)
		end
		return art.projectiles[kind] or art.projectiles.pea, size, angle
	end
	return shot.art or art.projectiles[kind] or art.projectiles.pea, size,
		portrait and kind == "cactus" and -math.pi / 2 or 0
end

return M
