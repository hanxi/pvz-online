-- 竖版 HUD 只负责排布；卡牌、冷却、售价和工具仍读取同一个 Hud / World。
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local text = require "src.ui.text"
local i18n = require "src.ui.i18n"
local sprites = require "src.view.sprites"
local Metrics = require "src.view.portrait_metrics"
local sun_art = require "src.view.sun"
local Rules = require "src.battle.rules"
local has_clip, clip = pcall(require, "soluna.material.clip")
local M = {}
local Hud = {}
Hud.__index = Hud
local CARD_W, CARD_H, PITCH = 180, 124, 204

local function icon(batch, name, x, y, size)
	local id = sprites.get(name)
	local w, h = sprites.size(name)
	if not id or w <= 0 or h <= 0 then return end
	local s = size / math.max(w, h)
	batch:layer(s, x, y)
	batch:add(id, -w / 2, -h / 2)
	batch:layer()
end

function M.new(scene, app)
	local self = setmetatable({ scene = scene, app = app, h = app.canvas.dh, scroll = 0 }, Hud)
	self.top = Metrics.bank_top(self.h)
	self.bank = theme.card(36, self.top, 828, 428)
	-- 取消区几何与卡牌栏同一组数字：拖放中松手落在这块里 = 取消本次落子。
	self.bank_rect = { x = 36, y = self.top, w = 828, h = 428 }
	self.status = theme.card(36, 24, 828, 136)
	self.card_clip = has_clip and clip.rect(804, 288) or nil
	local w, h = CARD_W, CARD_H
	if scene.clay then
		-- 试玩关每排四张卡，触控、冷却遮罩和按钮共用同一宽度。
		w, h = 184, 126
	end
	self.masks = {}
	for i = 1, 20 do self.masks[i] = theme.chunk(w, h * i / 20, 0x99243024, 12) end
	self.dim = theme.chunk(w, h, 0x77243024, 12)
	self.badge = theme.pill(52, 28, theme.colors.yellow)
	self.wave_bar = theme.bar(328, 12, { track = theme.colors.header, fill = theme.colors.lime, inset = 2 })
	self.pause = Button.new { x = 724, y = 36, w = 128, h = 112, style = 4,
		label = i18n.t "battle.pause", color = theme.colors.mint,
		on_click = function() if scene.world.state == "playing" then scene:toggle_pause() end end }
	self.cancel = Button.new { x = 724, y = self.top + 308, w = 128, h = 112, style = 4,
		label = i18n.t "battle.cancel", color = theme.colors.mint,
		on_click = function()
			scene.selected, scene.selected_slot, scene.tool, scene.glove_from, scene.cannon_from = nil, nil, nil, nil, nil
		end }
	self.tools = {}
	for i, entry in ipairs(scene.hud:tool_list(scene.world, true)) do
		local box = entry.box
		local b = Button.new { x = 48 + (i - 1) * 132, y = self.top + 308, w = 124, h = 112,
			label = "", style = 4, color = theme.colors.mint, active_color = theme.colors.primary,
			active_text = theme.colors.text_light,
			on_click = function()
				scene:play_input(app, 0, 1, box.x + box.w / 2, box.y + box.h / 2)
			end }
		b.entry = entry
		self.tools[#self.tools + 1] = b
	end
	if scene.world.iz then
		-- 时停按钮排在已有工具之后，避免和第一个工具按钮叠在一起。
		self.tools[#self.tools + 1] = Button.new { x = 48 + #self.tools * 132, y = self.top + 308, w = 124, h = 112,
			label = i18n.t "battle.time_stop", style = 4, color = theme.colors.mint,
			active_color = theme.colors.primary, active_text = theme.colors.text_light,
			on_click = function() scene:toggle_time_stop() end }
	end
	self.cards = {}
	local capacity = math.max(13, #(scene.hud.cards or {}), scene.level.conveyor and scene.level.conveyor.capacity or 0)
	for i = 1, capacity do
		local b = Button.new { x = 0, y = 0, w = w, h = h, label = "", style = 4,
			color = theme.colors.mint_hi, active_color = theme.colors.primary, active_text = theme.colors.text_light }
		b.on_click = function() if b.kind then scene:select_card(b.index, b.kind) end end
		self.cards[i] = b
	end
	if scene.hud.clay_style then
		local clay = require "src.ui.clay"
		self.bank = clay.bank(self.top)
		self.status = clay.panel(36, 24, 828, 136)
		self.plate = clay.fixed(54, 40, 264, 100, "cream", 50)
		self.price = clay.tile(86, 42, "honey", 21)
		self.wave_bar = clay.meter(328, 22)
		clay.button(self.pause, "leaf")
		clay.button(self.cancel, "berry")
		for _, b in ipairs(self.tools) do clay.button(b, "cream") end
		for _, b in ipairs(self.cards) do clay.button(b, "cream") end
	end
	self:sync()
	return self
end

function Hud:sync()
	local list = self.scene.hud:card_list(self.scene.world)
	self.count = #list
	self.scroll_max = math.max(0, math.ceil(self.count / 2) * PITCH - 24 - 804)
	self.scroll = math.min(self.scroll, self.scroll_max)
	for i, b in ipairs(self.cards) do
		local entry = list[i]
		b.kind, b.slot, b.index, b.data = entry and entry.kind, entry and entry.slot, entry and (entry.slot or i), entry
		if self.scene.clay then
			b.x, b.y = 58 + (i - 1) % 4 * 200, self.top + 18 + (i - 1) // 4 * 138
		else
			b.x, b.y = 48 + ((i - 1) // 2) * PITCH - self.scroll, self.top + 16 + ((i - 1) % 2) * 148
		end
	end
end

function Hud:in_bank(x, y)
	return x >= 48 and x < 852 and y >= self.top + 16 and y < self.top + 288
end

-- 取消区：底部卡牌栏整块（含工具行与「取消」按钮）。战场内拖动预览时松手落在这里
-- 算取消，并连选中一起清掉——玩家看得到预览消失，不会误种。
function Hud:cancel_zone(x, y)
	local r = self.bank_rect
	return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

function Hud:card_at(x, y)
	if not self:in_bank(x, y) then return end
	for i = 1, self.count do local b = self.cards[i]; if b:contains(x, y) then return b end end
end

function Hud:cancel_input()
	self.gesture = nil
	self.pause.pressed, self.cancel.pressed = false, false
	for _, b in ipairs(self.cards) do b.pressed, b.hover = false, false end
	for _, b in ipairs(self.tools) do b.pressed, b.hover = false, false end
end

function Hud:mouse_move(x, y)
	local gesture = self.gesture
	if gesture then
		local dx, dy = x - gesture.x, y - gesture.y
		if not gesture.action and math.max(math.abs(dx), math.abs(dy)) > 30 then
			-- 拖出卡栏上沿（指向战场）一律当拖放种植；在卡栏里横向滑才是翻卡栏。
			-- 否则从左边的卡拖到右边的格子会被误判成横向滑动。
			if y < self.top + 16 then
				gesture.action = "plant"
			else
				gesture.action = math.abs(dx) > math.abs(dy) and "scroll" or "plant"
			end
			if gesture.action == "plant" and gesture.card then
				self.scene.selected, self.scene.selected_slot, self.scene.tool = gesture.card.kind, gesture.card.slot, nil
			end
		end
		if gesture.action == "scroll" then
			self.scroll = math.max(0, math.min(self.scroll_max, gesture.scroll - dx))
			self:sync()
		end
	end
	for i = 1, self.count do self.cards[i]:mouse_move(self:in_bank(x, y) and x or -1, y) end
	self.pause:mouse_move(x, y)
	self.cancel:mouse_move(x, y)
	for _, b in ipairs(self.tools) do
		if self:tool_visible(b) then b:mouse_move(x, y) else b.hover = false end
	end
end

-- 返回 planted 表示卡牌拖放在世界层松手，其余输入由视图分派。
function Hud:mouse_button(button, state, x, y)
	if button ~= 0 then return false end
	if self.pause:mouse_button(button, state, x, y) then
		-- 只能在松开后清场：按下时清掉 pause.pressed 会让松开永远点不中，
		-- 暂停胶囊就只剩键盘能触发。
		if state == 0 then self:cancel_input() end
		return true
	end
	if self.scene.paused or self.scene.world.state ~= "playing" then return false end
	if self.cancel:mouse_button(button, state, x, y) then return true end
	for _, b in ipairs(self.tools) do
		if self:tool_visible(b) and b:mouse_button(button, state, x, y) then return true end
	end
	if state == 1 and self:in_bank(x, y) then
		local card = self:card_at(x, y)
		self.gesture = { card = card, x = x, y = y, scroll = self.scroll }
		if card then card.pressed = true end
		return true
	elseif state == 0 and self.gesture then
		local gesture = self.gesture
		self.gesture = nil
		for _, b in ipairs(self.cards) do b.pressed = false end
		if gesture.action == "plant" and gesture.card then return true, true end
		if not gesture.action and gesture.card and gesture.card:contains(x, y) then gesture.card.on_click() end
		return true
	end
	return false
end

function Hud:mouse_scroll(y, x)
	x, y = tonumber(x) or 0, tonumber(y) or 0
	self.scroll = math.max(0, math.min(self.scroll_max, self.scroll + (x ~= 0 and x or -y) * PITCH))
	self:sync()
end

function Hud:tool_visible(button)
	return not button.entry or button.entry.key ~= "gold_coffee" or self.scene.world.gold_tool == true
end

function Hud:resource_target(coin)
	return coin and 536 or 96, coin and 132 or 88
end

function Hud:draw(batch, t)
	local scene, world, c = self.scene, self.scene.world, theme.colors
	self:sync()
	self.status.draw(batch)
	if self.plate then self.plate:draw(batch) end
	sun_art.draw(batch, 96, 88, 72)
	text.draw(batch, 6, tostring(math.floor(scene.sun_shown or world.sun)), 144, 36, 224, 112, c.text_ink, "l")
	if world.god then
		text.draw(batch, 4, i18n.t("battle.god_wave", world.god.plane, world.god.wave), 372, 40, 328, 68, c.text_ink)
	else
		local label = world.iz and i18n.t("battle.iz_status", world.brains or 0, world.brain_total or 0, #world.plants)
			or i18n.t("battle.wave", math.min(world.next_wave, #world.level.waves), #world.level.waves)
		text.draw(batch, 4, label, 372, 40, 328, 68, scene.hud.clay_style and c.text_cream or c.text_ink)
		self.wave_bar:draw(batch, 372, scene.hud.clay_style and 104 or 116, world.iz and 0 or world:wave_progress(), scene.hud.clay_style)
	end
	if world.money ~= nil then text.draw(batch, 8, i18n.t("battle.gold_money", world.money), 372, 132, 328, 24, scene.hud.clay_style and c.text_cream or c.text_dim) end
	self.pause.label = i18n.t(scene.paused and "battle.resume" or "battle.pause")
	self.pause:draw(batch, t)
	self.bank.draw(batch)
	if self.card_clip then batch:add(self.card_clip, 48, self.top + 16) end
	for i = 1, self.count do
		local b = self.cards[i]
		local card, def = b.data, scene.hud:def_of(b.kind)
		if def then
			local cd = world:cooldown_left(b.kind, b.slot)
			local cost = b.slot and not world.iz and world:plant_price(b.kind, b.slot) or def.cost
			local selected = scene.selected == b.kind and (not b.slot or scene.selected_slot == b.slot)
			b.active = selected
			b:draw(batch, t)
			local color = selected and c.text_light or c.text_ink
			local price = world.conveyor and "-" or tostring(cost or 0)
			if scene.hud.clay_style then
				local title = world.level.card_names and world.level.card_names[b.kind] or i18n.unit_name(b.kind, def.name)
				text.draw(batch, 8, title, b.x + 4, b.y + 7, b.w - 8, 34, color)
				local art = scene.hud:card_visual(b.kind)
				if art and art.art then icon(batch, b.kind, b.x + 47, b.y + 74, 72)
				elseif art and art.rig then art.rig:draw(batch, b.x + 47, b.y + 104) end
				self.price:draw(batch, b.x + 85, b.y + 55)
				text.draw(batch, 8, price, b.x + 85, b.y + 52, 86, 42, c.text_ink)
			else
				text.draw(batch, 8, i18n.unit_name(b.kind, def.name), b.x + 4, b.y + 4, CARD_W - 8, 40, color)
				local art = scene.hud:card_visual(b.kind)
				if art and art.art then icon(batch, b.kind, b.x + CARD_W / 2, b.y + 72, 62)
				elseif art and art.rig then art.rig:draw(batch, b.x + CARD_W / 2, b.y + 100) end
				text.draw(batch, 8, price, b.x + 4, b.y + 102, CARD_W - 8, 24, color)
			end
			if card.secondary then
				self.badge:draw(batch, b.x + 4, b.y + 44)
				text.draw(batch, 8, i18n.t "adventure.secondary_badge", b.x + 4, b.y + 44, 52, 28, c.text_ink)
			end
			if not world.conveyor and cd > 0 then
				local recharge = scene.level.adventure and Rules.adventure_card_cooldown[b.kind] or def.cd
				local step = scene.hud.cooldown_mask_step(cd, recharge)
				local mask = self.masks[step]
				mask:draw(batch, b.x, b.y + b.h - mask.h)
				text.draw(batch, 4, ("%ds"):format(math.ceil(cd)), b.x, b.y + (scene.clay and 41 or 48), b.w, 44, c.text_light)
			elseif not world.conveyor and world.sun < (cost or 0) then self.dim:draw(batch, b.x, b.y) end
		end
	end
	if self.card_clip then batch:add(clip.rect()) end
	for _, b in ipairs(self.tools) do
		if not self:tool_visible(b) then goto next_tool end
		local entry = b.entry
		b.active = entry and scene.tool == entry.key or not entry and scene.time_stop
		if not entry then
			-- 时停按钮的开关文案跟横版一致，不能只靠颜色区分。
			b.label = i18n.t(scene.time_stop and "battle.time_stop_on" or "battle.time_stop")
		end
		if entry and entry.label then
			b.label = entry.key == "gold_coffee" and i18n.t(entry.label, world.money or 0) or i18n.t(entry.label)
			if entry.key == "glove" and (world.glove_timer or 0) > 0 then b.label = tostring(math.ceil(world.glove_timer)) end
			if entry.key == "fertilizer" then b.label = b.label .. "\n" .. tostring(world.fertilizer_stock or 0) end
		end
		local tool_icon = entry and entry.icon
		if tool_icon and (entry.key == "fertilizer" or entry.key == "gold_coffee") then b.label = "" end
		if tool_icon and entry.key == "hammer" then
			local left = math.ceil(world.hammer_ready_at - world.time - 1e-9)
			b.label = left > 0 and tostring(left) or ""
			if left > 0 then tool_icon = nil end
		end
		b:draw(batch, t)
		if tool_icon and entry.key == "fertilizer" then
			local count = world.fertilizer_stock
			local label = count > 0 and tostring(count) or ("%ds"):format(math.ceil(world.fertilizer_due - world.time))
			icon(batch, tool_icon, b.x + b.w / 2, b.y + 38, 54)
			text.draw(batch, 2, label, b.x, b.y + 66, b.w, 36, theme.colors.text_ink)
		elseif tool_icon then
			icon(batch, tool_icon, b.x + b.w / 2, b.y + b.h / 2, 70)
		end
		::next_tool::
	end
	self.cancel:draw(batch, t)
	if scene.selected and not scene.clay then
		local def = scene.hud:def_of(scene.selected)
		text.draw(batch, 4, i18n.unit_name(scene.selected, def and def.name or scene.selected),
			36, self.top - 60, 828, 48, c.text_cream)
	end
end

return M
