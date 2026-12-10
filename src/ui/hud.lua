-- 战斗 HUD：阳光、卡槽、冷却、选中框、暂停、波次进度。
-- 所有 quad 在构造时预生成（soluna 每帧重建 quad 会持续产生 GPU 资源）。
local quad = require "soluna.material.quad"
local text = require "src.ui.text"
local sprites = require "src.view.sprites"
local Rules = require "src.battle.rules"
local config = require "src.config"

local Hud = {}
Hud.__index = Hud

local CARD_W, CARD_H, CARD_GAP = 96, 112, 10
local CARD_X, CARD_Y = 300, 22
-- 顶栏高度按 APK 帧量测：棕色条 0..136，138 起已是草坪。
-- 超过 Pool 场景的网格上沿（grid.y=172）就会把第 1 行植物的头顶压暗。
local TOP_BAR_H = 138
local PAUSE = { x = 1796, y = 30, w = 92, h = 60 }
local BAR = { x = 1240, y = 1028, w = 380, h = 26 }

local MASK_STEPS = 20

function Hud.new(level)
	local self = setmetatable({}, Hud)
	self.level = level
	self.iz = level.mode == "iz"
	self.packet = sprites.get "packet"
	self.overlay_alpha = 0
	-- IZ 的卡组是僵尸（花阳光放僵尸），普通关是植物
	self.deck = (self.iz and level.izZombies) or level.deck

	self.top_bar = quad.quad(config.design.w, TOP_BAR_H, 0xcc0d1a0d)
	self.top_line = quad.quad(config.design.w, 3, 0x33ffffff)
	self.pause_bg = quad.quad(PAUSE.w, PAUSE.h, 0xcc204020)
	self.bar_bg = quad.quad(BAR.w, BAR.h, 0xaa000000)
	self.sel_h = quad.quad(CARD_W, 4, 0xffffe066)
	self.sel_v = quad.quad(4, CARD_H, 0xffffe066)
	self.dim = quad.quad(CARD_W, CARD_H, 0x66101808)

	self.bar_fill = {}
	for i = 1, 100 do
		self.bar_fill[i] = quad.quad(math.floor(BAR.w * i / 100), BAR.h - 8, 0xff77c94a)
	end

	self.cards = {}
	for i, kind in ipairs(self.deck or {}) do
		local x = CARD_X + (i - 1) * (CARD_W + CARD_GAP)
		local masks = {}
		for k = 1, MASK_STEPS do
			masks[k] = quad.quad(CARD_W, math.floor(CARD_H * k / MASK_STEPS), 0xaa050a05)
		end
		self.cards[i] = {
			kind = kind,
			x = x,
			y = CARD_Y,
			w = CARD_W,
			h = CARD_H,
			masks = masks,
		}
	end
	return self
end

function Hud:def_of(kind)
	if self.iz then
		return Rules.zombies[kind]
	end
	return Rules.plants[kind]
end

function Hud:card_at(x, y, world)
	-- 传送带关：卡位显示的是带上现有的卡，不是固定卡组
	if world and world.conveyor then
		for i, kind in ipairs(world.conveyor.items) do
			local cx = CARD_X + (i - 1) * (CARD_W + CARD_GAP)
			if x >= cx and x < cx + CARD_W and y >= CARD_Y and y < CARD_Y + CARD_H then
				return i, kind
			end
		end
		return nil
	end
	for i, card in ipairs(self.cards) do
		if x >= card.x and x < card.x + card.w and y >= card.y and y < card.y + card.h then
			return i, card.kind
		end
	end
	return nil
end

function Hud:card_list(world)
	if not world.conveyor then
		return self.cards
	end
	local out = {}
	for i, kind in ipairs(world.conveyor.items) do
		out[i] = {
			kind = kind,
			x = CARD_X + (i - 1) * (CARD_W + CARD_GAP),
			y = CARD_Y,
			w = CARD_W,
			h = CARD_H,
		}
	end
	return out
end

function Hud:pause_at(x, y)
	return x >= PAUSE.x and x < PAUSE.x + PAUSE.w and y >= PAUSE.y and y < PAUSE.y + PAUSE.h
end

function Hud:draw(batch, world, scene)
	batch:add(self.top_bar, 0, 0)
	batch:add(self.top_line, 0, TOP_BAR_H - 3)

	-- 阳光
	local sun_icon = sprites.get "sun"
	if sun_icon then
		local sw, sh = sprites.size "sun"
		local s = 58 / math.max(sw, sh)
		batch:layer(s, 46, 34)
		batch:add(sun_icon, 0, 0)
		batch:layer()
	else
		batch:add(self.pause_bg, 46, 34)
	end
	text.draw(batch, 6, tostring(world.sun), 108, 26, 190, 66)

	for _, card in ipairs(self:card_list(world)) do
		local def = self:def_of(card.kind)
		if not def then
			goto continue
		end
		local cd = world:cooldown_left(card.kind)
		local affordable = world.conveyor ~= nil or (world.sun >= def.cost and cd <= 0)
		local selected = scene.selected == card.kind

		if self.packet then
			batch:layer(0.94, card.x, card.y)
			batch:add(self.packet, 0, 0)
			batch:layer()
		else
			batch:add(self.bar_bg, card.x, card.y)
		end

		local art = sprites.get(card.kind)
		if art then
			local aw, ah = sprites.size(card.kind)
			local s = math.min(66 / aw, 66 / ah)
			batch:layer(s, card.x + (card.w - aw * s) / 2, card.y + 24)
			batch:add(art, 0, 0)
			batch:layer()
		end

		text.draw(batch, 2, def.name, card.x, card.y + card.h - 62, card.w, 24)
		text.draw(batch, 4, world.conveyor and "-" or tostring(def.cost),
			card.x, card.y + card.h - 32, card.w, 28)

		if cd > 0 and not world.conveyor then
			local k = math.ceil(cd / def.cd * MASK_STEPS)
			k = math.max(1, math.min(MASK_STEPS, k))
			batch:add(card.masks and card.masks[k] or self.dim, card.x, card.y)
		elseif not affordable then
			batch:add(self.dim, card.x, card.y)
		end

		if selected then
			batch:add(self.sel_h, card.x, card.y)
			batch:add(self.sel_h, card.x, card.y + card.h - 4)
			batch:add(self.sel_v, card.x, card.y)
			batch:add(self.sel_v, card.x + card.w - 4, card.y)
		end
		::continue::
	end

	batch:add(self.pause_bg, PAUSE.x, PAUSE.y)
	text.draw(batch, 2, scene.paused and "继续" or "暂停", PAUSE.x, PAUSE.y + 16, PAUSE.w, PAUSE.h - 16)

	-- 波次进度（IZ 没有波次，换成“脑子 / 剩余植物”）
	batch:add(self.bar_bg, BAR.x, BAR.y)
	if self.iz then
		local left = #world.plants
		text.draw(batch, 2, ("脑子 %d/%d · 剩余植物 %d"):format(
			world.brains or 0, world.brain_total or 0, left), BAR.x, BAR.y - 34, BAR.w, 26)
		return
	end
	local prog = world:wave_progress()
	local idx = math.floor(prog * 100 + 0.5)
	if idx > 0 then
		batch:add(self.bar_fill[math.min(100, idx)], BAR.x + 4, BAR.y + 4)
	end
	local wave_no = math.min(world.next_wave, #world.level.waves)
	text.draw(batch, 2, ("%d / %d 波"):format(wave_no, #world.level.waves), BAR.x, BAR.y - 34, BAR.w, 26)
end

return Hud