-- 实体外观：把 World 的植物/僵尸同步为骨骼播放器实例。
-- 没有骨架的实体（纯数据融合体 / 美术缺口）退到图集里的卡面立绘做静态兜底：
-- 宁可是张不动的图，也不要在草坪上隐形（见 AGENTS.md「实体在关卡里隐形」）。
local rig = require "src.view.rig"
local sprites = require "src.view.sprites"
local rigs = require "gen.rigs"

local M = {}
local Actors = {}
Actors.__index = Actors

-- 实体高度按格高比例缩放：基准是 5 行草坪（格高 120 → 植物 118 / 僵尸 190），
-- 6 行泳池、7 行大地图、屋顶等场景的实体随格高一起缩，与背景保持同一比例。
local BASE_CELL_H = 120
local PLANT_HEIGHT = 118
local ZOMBIE_HEIGHT = 190
-- 调试：PVZ_FLIP_TEST=1 强制全部僵尸水平镜像；=2 隔一个镜像（同屏正常/镜像对照）
-- 正常游戏里朝向由 zombie.flip 控制
local FLIP_TEST = tonumber(os.getenv("PVZ_FLIP_TEST") or "")

function M.new(opts)
	local cell_h = (opts and opts.cell_h) or BASE_CELL_H
	return setmetatable({
		plants = {},   -- [id] = { rig, entity }
		zombies = {},  -- [id] = { rig, entity }
		appear = {},   -- kind -> { rig = true } / { sprite = id, w, h } / false（确认无外观）
		plant_h = PLANT_HEIGHT * cell_h / BASE_CELL_H,
		zombie_h = ZOMBIE_HEIGHT * cell_h / BASE_CELL_H,
	}, Actors)
end

-- 外观判定（带缓存）：骨骼优先；没有骨骼但图集里有立绘就用立绘。
-- 注意：rigs 里有条目不等于骨架数据已载入（流式包还没到时 rig.new 会失败），
-- 所以即使走骨骼也把立绘一起记下来当兜底，避免“有骨架但本帧画不出来”。
function Actors:appearance(kind)
	local got = self.appear[kind]
	if got ~= nil then
		return got or nil
	end
	local art = sprites.get(kind)
	local w, h = 0, 0
	if art then
		w, h = sprites.size(kind)
	end
	if rigs[kind] then
		got = { rig = true, sprite = art, w = w, h = h }
	elseif art then
		got = { sprite = art, w = w, h = h }
	elseif sprites.known(kind) then
		return nil      -- 图集里有，但所在包本帧还没上：不要缓存成“无外观”
	else
		got = false
	end
	self.appear[kind] = got
	return got or nil
end

-- 立绘兜底：脚底中心对齐 (x, y)，高度按实体目标高度（与骨骼同一口径）
local function draw_portrait(batch, look, x, y, height)
	if not look or not look.sprite or look.h <= 0 then
		return
	end
	local s = height / look.h
	batch:layer(s, x - look.w * s / 2, y - look.h * s)
	batch:add(look.sprite, 0, 0)
	batch:layer()
end

local function make_rig(kind, height)
	local info = rigs[kind]
	if not info then
		return nil
	end
	return rig.new(kind, { unit = height / info.height })
end

function Actors:plant_actor(plant)
	local actor = self.plants[plant.id]
	if not actor then
		local r = make_rig(plant.kind, self.plant_h)
		if not r then
			return nil
		end
		r:play("idle")
		-- age 用来播“种下弹出”的第一次缩放（客户端种植没有独立 clip，
		-- 但落土那一下有明显弹出；0.28s 内从 0.62 长到 1.06 再回 1）。
		actor = { rig = r, entity = plant, age = 0 }
		self.plants[plant.id] = actor
	end
	return actor
end

function Actors:zombie_actor(zombie)
	local actor = self.zombies[zombie.id]
	if not actor then
		local r = make_rig(zombie.kind, self.zombie_h)
		if not r then
			return nil
		end
		r:play(zombie.state == "walk" and "walk" or "attack")
		actor = { rig = r, entity = zombie }
		self.zombies[zombie.id] = actor
	end
	return actor
end

function Actors:update(world, dt)
	local seen = {}
	for _, plant in ipairs(world.plants) do
		seen[plant.id] = true
		local actor = self:plant_actor(plant)
		if actor then
			actor.entity = plant
			actor.age = math.min(1, (actor.age or 0) + dt)
			local rig = actor.rig
			if plant.anim == "shoot" and rig:has_state("shoot") then
				rig:play("shoot", true)
			elseif rig.state == "shoot" and rig.time < rig:clip_length() then
				-- 逻辑层的发射计时（0.5s）比 shoot clip（约 1.03s）短，
				-- 直接切回 idle 会把发射动作腰斩（头部回弹），看起来像“顿一下”。
				-- 这里让 shoot 自己播完（once 会在末尾 clamp），下一帧再回 idle。
			else
				rig:play("idle")
			end
			actor.rig:update(dt)
		end
	end
	for id in pairs(self.plants) do
		if not seen[id] then
			self.plants[id] = nil
		end
	end

	seen = {}
	for _, zombie in ipairs(world.zombies) do
		seen[zombie.id] = true
		local actor = self:zombie_actor(zombie)
		if actor then
			actor.entity = zombie
			if zombie.state == "die" then
				actor.rig:play("die", true)
			elseif zombie.state == "attack" then
				actor.rig:play("attack")
			else
				-- walk2 是直立的小步变体（头部几乎不摆动），与 walk 混用会让
				-- 一半僵尸显得在滑步；统一用客户端主走路循环。
				actor.rig:play("walk")
			end
			actor.rig:update(dt)
		end
	end
	for id in pairs(self.zombies) do
		if not seen[id] then
			self.zombies[id] = nil
		end
	end
end

-- 种植弹出：前半段快速长高，后半段轻微过冲回落。u∈[0,1)
local function pop_scale(age)
	local u = age / 0.28
	if u >= 1 then
		return 1
	end
	-- ease-out-back 的轻量版：0.62 → 1.06 → 1.0
	if u < 0.55 then
		local t = u / 0.55
		return 0.62 + 0.44 * (1 - (1 - t) * (1 - t))
	end
	local t = (u - 0.55) / 0.45
	return 1.06 - 0.06 * t
end

function Actors:draw_plants(batch, world, placeholder)
	for _, plant in ipairs(world.plants) do
		local actor = self.plants[plant.id]
		if actor then
			local s = pop_scale(actor.age or 1)
			actor.rig:draw(batch, plant.x, plant.y, s)
		else
			local look = self:appearance(plant.kind)
			if look and look.sprite then
				draw_portrait(batch, look, plant.x, plant.y, self.plant_h)
			elseif placeholder then
				-- 真缺美术的实体（aliases.json 里记的 known gap）至少画个占位，
				-- 否则玩家花了阳光却看不到自己种了什么。
				placeholder(batch, plant)
			end
		end
	end
end

-- 僵尸按行、再按 x 排序：上排/靠左先画，保证遮挡关系正确。
local function zombie_sort(a, b)
	if a.row == b.row then
		return a.x < b.x
	end
	return a.row < b.row
end

function Actors:draw_zombies(batch, world)
	local list = {}
	for _, zombie in ipairs(world.zombies) do
		list[#list + 1] = zombie
	end
	table.sort(list, zombie_sort)
	for _, zombie in ipairs(list) do
		local actor = self.zombies[zombie.id]
		if actor then
			local flip = zombie.flip
			if FLIP_TEST == 1 then
				flip = true
			elseif FLIP_TEST == 2 then
				flip = (zombie.id % 2 == 0)
			elseif FLIP_TEST == 3 then
				-- 同一姿态并排画两遍：左正常、右镜像，用于直接比像素（texquad vs perspective_quad）
				actor.rig:draw(batch, zombie.x - 90, zombie.y, nil, false)
				actor.rig:draw(batch, zombie.x + 90, zombie.y, nil, true)
			else
				actor.rig:draw(batch, zombie.x, zombie.y, nil, flip)
			end
		else
			-- 立绘兜底不处理镜像：客户端僵尸立绘本身朝左，与 walk 默认朝向一致
			draw_portrait(batch, self:appearance(zombie.kind), zombie.x, zombie.y, self.zombie_h)
		end
	end
end

return M