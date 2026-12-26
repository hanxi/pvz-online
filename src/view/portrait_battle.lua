-- 竖版普通草坪原型。侧视骨架仅作占位，不把整张画面旋转成竖版成品。
local Projection = require "src.view.battle_projection"
local Metrics = require "src.view.portrait_metrics"
local theme = require "src.ui.theme"
local text = require "src.ui.text"
local sprites = require "src.view.sprites"
local sun_art = require "src.view.sun"
local i18n = require "src.ui.i18n"
local PortraitHud = require "src.ui.portrait_hud"
local PortraitWorld = require "src.view.portrait_world"
local PortraitOverlay = require "src.ui.portrait_overlay"
local has_clip, clip = pcall(require, "soluna.material.clip")
local M = {}
local View = {}
View.__index = View

local function icon(batch, name, x, y, size, angle)
	local id = sprites.get(name)
	local w, h = sprites.size(name)
	if not id or w <= 0 or h <= 0 then return end
	batch:layer(size / math.max(w, h), angle or 0, x, y)
	batch:add(id, -w / 2, -h / 2)
	batch:layer()
end

function M.new(scene, app)
	local self = setmetatable({}, View)
	self.h = app.canvas.dh
	self.backdrop = scene.hud.clay_style and require("src.ui.clay").backdrop(self.h, Metrics.bank_top(self.h)) or theme.backdrop()
	self.hud = PortraitHud.new(scene, app)
	self.projection = Projection.new(scene.board, Metrics.battlefield(self.h))
	local p, c = self.projection, theme.colors
	self.world_view = PortraitWorld.new(scene, p)
	self.highlight = theme.chunk(p.cw - 4, p.ch - 4, 0x88b5d9a8, 6)
	self.highlight_bad = theme.chunk(p.cw - 4, p.ch - 4, 0x88b64936, 6, { rim = 2, rim_color = 0xffb64936 })
	self.field_clip = has_clip and clip.rect(828, p.h + 130) or nil
	self.lesson_panel = theme.frame(36, 220, 828, 72, theme.colors.cream, 18)
	self.name_band = theme.text_band(828, 52)
	self.hint_band = theme.text_band(828, 60)
	self.toast_band = theme.text_band(828, 54)
	self.pause, self.cards = self.hud.pause, self.hud.cards
	self.overlay_ui = PortraitOverlay.new(scene, self)
	return self
end

function View:cancel_input()
	self.gesture, self.hover_col, self.hover_row = nil, nil, nil
	self.hud:cancel_input()
	self.overlay_ui:cancel_input()
end

function View:mouse_move(scene, x, y)
	self.hover_col, self.hover_row = self.projection:cell_at(x, y)
	self.hud:mouse_move(x, y)
	self.overlay_ui:mouse_move(x, y)
	self.mx, self.my = x, y
	if self.hover_col then scene.mx, scene.my = self.projection:input_point(x, y) end
end

function View:world_click(scene, app, x, y)
	if not self.projection:cell_at(x, y) then
		local slot = scene.host and scene.host.slot or 1
		if scene.world.held_equipment[slot] then scene:play_input(app, 0, 1, -1, -1, true); return true end
		return false
	end
	local wx, wy = self.projection:input_point(x, y)
	scene:play_input(app, 0, 1, wx, wy, true)
	return true
end

function View:sun_position(sun)
	return self.world_view:sun_position(sun)
end

function View:mouse_button(scene, app, button, state, x, y)
	if button ~= 0 then return end
	if self.overlay_ui:mouse_button(button, state, x, y) then return end
	local consumed, planted = self.hud:mouse_button(button, state, x, y)
	if consumed then
		if planted and not self:world_click(scene, app, x, y) then scene.selected, scene.selected_slot = nil, nil end
		self.gesture = nil
		return
	end
	if scene.world.state ~= "playing" then return end
	if state == 1 then
		-- 业火与横版同口径：可用且没拿工具时，点格即释放，优先于拾取与种植。
		local god = scene.world.god
		if god and god.fire_level > 0 and not scene.tool and self.projection:cell_at(x, y) then
			self.gesture = nil
			local wx, wy = self.projection:input_point(x, y)
			scene:play_input(app, 0, 1, wx, wy, true)
			return
		end
		local slot = scene.host and scene.host.slot or 1
		if not scene.world.held_equipment[slot] and not scene.tool then
			for i = #scene.world.equipment, 1, -1 do
				local part = scene.world.equipment[i]
				local px, py = self.world_view:equipment_position(part)
				if not part.held_by and part.life > 0 and (px - x)^2 + (py - y)^2 <= 56^2 then
					self.gesture = { equipment = part, sx = px, sy = py }
					return
				end
			end
		end
		for i = #scene.world.suns, 1, -1 do
			local sun = scene.world.suns[i]
			local sx, sy = self:sun_position(sun)
			if not sun.auto_scale and (sx - x)^2 + (sy - y)^2 <= 55^2 then
				self.gesture = { sun = sun, sx = sx, sy = sy }
				return
			end
		end
		local col, row = self.projection:cell_at(x, y)
		if col then self.gesture = { col = col, row = row } end
	else
		local gesture = self.gesture
		self.gesture = nil
		local col, row = self.projection:cell_at(x, y)
		if gesture and gesture.equipment then
			if (gesture.sx - x)^2 + (gesture.sy - y)^2 <= 56^2 then
				scene:do_cmd { k = "pick_machine_fragment", id = gesture.equipment.id }
				scene.selected, scene.selected_slot = nil, nil
			end
		elseif gesture and gesture.sun then
			if (gesture.sx - x)^2 + (gesture.sy - y)^2 <= 55^2 then
				scene:do_cmd { k = "collect", id = gesture.sun.id }
			end
		elseif gesture and gesture.col then
			-- 点格种植走「松手确认」：预览跟着手指走，松手落在哪一格就按哪一格结算
			-- （轻点与拖动同一条路径，不再要求松手格等于按下格）。
			-- 松手落在战场外一律取消（此时预览已经消失）；落进底部卡牌栏取消区连选中一起清掉。
			if col then
				self:world_click(scene, app, x, y)
			elseif self.hud:cancel_zone(x, y) then
				scene.selected, scene.selected_slot = nil, nil
			end
		end
	end
end

function View:mouse_scroll(app, y, x)
	if self.overlay_ui:mouse_scroll(y) then return end
	if app.mouse and self.hud:in_bank(app.mouse.dx, app.mouse.dy) then self.hud:mouse_scroll(y, x) end
end

function View:draw(scene, app, t)
	local batch, world, c = app.batch, scene.world, theme.colors
	local p, board = self.projection, scene.board
	self.backdrop.draw(batch)
	local god = world.god
	if self.field_clip then batch:add(self.field_clip, 36, 220) end
	local zoom, shift = self.overlay_ui:camera()
	local camera = zoom ~= 1 or shift ~= 0
	if camera then batch:layer(zoom, 0, 450 * (1 - zoom), (p.y + p.h / 2) * (1 - zoom) + shift) end
	self.world_view:ground(batch)
	scene:draw_projected_mowers(batch, p)
	self.world_view:magnet_links(batch)
	scene.actors:draw_projected(batch, world, p, function(b, plant, y, x)
		local def = scene.hud:def_of(plant.kind)
		text.draw(b, 8, i18n.unit_name(plant.kind, def and def.name or plant.kind),
			x - p.cw / 2, y - p.ch * 0.8, p.cw, p.ch * 0.8, c.text_cream)
	end)
	self.world_view:equipment(batch)
	self.world_view:statuses(batch)
	self.world_view:projectiles(batch)
	self.world_view:effects(batch)
	self.world_view:fog_overlay(batch)
	self.world_view:suns(batch)
	if self.hover_col and scene.selected then
		local col, row = self.hover_col, self.hover_row
		local valid
		if world.iz then
			local ok, _, spawn_col = world:can_place_zombie(scene.selected, row, col)
			valid, col = ok, spawn_col or col
		else valid = world:can_plant(col, row, scene.selected, false, scene.selected_slot) end
		local x, y = p:cell_rect(col, row)
		local highlight = valid and self.highlight or self.highlight_bad
		highlight:draw(batch, x + 2, y + 2)
		scene.actors:draw_ghost(batch, scene.selected, x + p.cw / 2, y + p.ch * 0.8,
			world.iz, math.min(p.cw, p.ch) * (world.iz and 1.04 or 0.76), true)
	end
	if camera then batch:layer() end
	if self.field_clip then batch:add(clip.rect()) end
	-- 入口区那两条带子必须画在实体之后：入场僵尸会压过名称/提示文字，正文对比度会掉到 4.5:1 以下。
	if not god and not scene.clay then
		self.name_band:draw(batch, 36, 174)
		text.draw(batch, 8, scene.portrait_demo and i18n.t "battle.portrait_preview" or scene.level.name or "",
			36, 180, 828, 40, c.text_cream)
	end
	-- 教程提示 / 联机等待 / 入口提示共用入口区那一条，不互相叠字；toast 出现时整条让位给它。
	local toast_on = scene.toast and scene.toast_t > 0
	local lesson = scene:lesson_text()
	if not toast_on and lesson and not scene.intro_active and not scene.paused and world.state == "playing" then
		-- theme.frame 的 draw 是方法（self, batch），必须用冒号调用。
		self.lesson_panel:draw(batch)
		text.draw(batch, 4, i18n.t(lesson), 36, 220, 828, 72, c.text_ink)
	elseif not toast_on and scene.match_waiting then
		self.hint_band:draw(batch, 36, 220)
		text.draw(batch, 4, i18n.t "match.waiting", 36, 226, 828, 48, c.text_yellow)
	elseif not toast_on and scene.clay then
		local title = world.level.card_names[scene.selected] or "僵尸从上方进攻"
		text.draw(batch, 4, title, 36, 196, 828, 48, c.text_cream)
	elseif not toast_on and not god then
		self.hint_band:draw(batch, 36, 220)
		text.draw(batch, 4, i18n.t "battle.portrait_entry", 36, 226, 828, 48, c.text_cream)
	end
	self.hud:draw(batch, t)
	self.overlay_ui:god_summary(batch)
	self.world_view:suns(batch, true)
	if scene.hud.hammer_icon then scene:draw_hammer(batch, p, self.mx, self.my) end
	if self.mx and self.my and not scene.paused then
		local slot = scene.host and scene.host.slot or 1
		local equipment = world.held_equipment[slot]
		if equipment then self.world_view:equipment_icon(batch, equipment, self.mx, self.my)
		elseif scene.tool == "gold_coffee" and scene.hud.coffee_icon then
			icon(batch, scene.hud.coffee_icon, self.mx, self.my - 35, 70)
		elseif scene.tool == "shovel" or scene.tool == "glove" then
			icon(batch, scene.tool == "shovel" and "fx_shovel" or "fx_glove", self.mx, self.my - 32, 70)
		end
	end
	for _, f in ipairs(scene.sun_fly) do
		local u = math.min(1, f.t / 0.55)
		local e = u * u * (3 - 2 * u)
		local x, y = p:point(f.x, f.y)
		sun_art.draw(batch, x + (100 - x) * e, y + (88 - y) * e - 60 * math.sin(u * math.pi), 76 - 38 * e)
	end
	-- toast 走入口区那条带子（220）：原先画在 hud.top - 66，会压住防线那一排的割草机。
	if toast_on and scene.clay then
		text.draw(batch, 8, scene.toast, 132, 198, 636, 42, c.text_cream)
	elseif toast_on then
		self.toast_band:draw(batch, 36, 220)
		text.draw(batch, 8, scene.toast, 36, 226, 828, 42, c.text_cream)
	end
	self.overlay_ui:draw(batch, t)
end

return M
