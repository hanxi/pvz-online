-- 诸神图鉴：基础植物 100 币 / 升级路线 50 币 / 战术满阶 300 币。
local God = require "src.modes.god"
local Save = require "src.save"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local clay = require "src.ui.clay"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local audio = require "src.audio.audio"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }
local PAGE_SIZE = 12
local COLS = 2
local ROWS = 6

local function plant_label(name)
	local st = God.plant_stat(name)
	return (st and st.name) or name
end

local function route_label(path)
	local names = {}
	for i, plant in ipairs(path) do names[i] = plant_label(plant) end
	return table.concat(names, " > ")
end

function M:preload()
	return require("src.boot.assets").hub_need()
end

function M:enter(app)
	Common.setup(self)
	self.base_buttons = {}
	self.buttons = self.base_buttons
	self.confirm = nil
	self.confirm_buttons = nil
	self.tab = "plants"
	self.page = 1
	self.toast = nil
	self.toast_t = 0
	Common.back(self, app, "travel")
	self.tab_buttons = {}
	for i, key in ipairs({ "plants", "routes", "tactics" }) do
		local b = Button.new {
			x = 150 + (i - 1) * 250, y = 280, w = 230, h = 54, radius = 14, style = 8,
			label = i18n.t("god.tab_" .. key), color = theme.colors.cream,
			on_click = function()
				self.tab = key
				self.page = 1
				if self.meta_list then self.meta_list.scroll = 0 end
				audio.play "select"
			end,
		}
		self.tab_buttons[key] = b
		self.base_buttons[#self.base_buttons + 1] = b
	end
	self.prev_btn = Button.new {
		x = 1420, y = 850, w = 140, h = 54, label = "<", style = 8, color = theme.colors.cream,
		on_click = function() if self.page > 1 then self.page = self.page - 1 end end,
	}
	self.next_btn = Button.new {
		x = 1580, y = 850, w = 140, h = 54, label = ">", style = 8, color = theme.colors.cream,
		on_click = function() if self.page < self:page_count() then self.page = self.page + 1 end end,
	}
	self:relayout(app)
	audio.music "menu"
end

function M:relayout(app)
	local height = app.canvas and app.canvas.dh or 1080
	Common.relayout(self, app, PAGE_SIZE * 184 + 20, { top = 396, bottom = height - 284 })
	self.row_plain = clay.tile(self.portrait and 792 or 800, self.portrait and 164 or 68, "cream", 14)
	self.row_owned = clay.tile(self.portrait and 792 or 800, self.portrait and 164 or 68, "leaf", 14)
	self.prev_btn.meta_landscape = self.prev_btn.meta_landscape or { self.prev_btn.x, self.prev_btn.y, self.prev_btn.w, self.prev_btn.h }
	self.next_btn.meta_landscape = self.next_btn.meta_landscape or { self.next_btn.x, self.next_btn.y, self.next_btn.w, self.next_btn.h }
	if self.portrait then
		for i, key in ipairs { "plants", "routes", "tactics" } do
			self.tab_buttons[key]:set_bounds(48 + (i - 1) * 268, 260, 248, 112)
			self.tab_buttons[key].style = 4
		end
		self.back_button:set_bounds(48, height - 150, 384, 112)
		self.prev_btn:set_bounds(456, height - 150, 176, 112)
		self.next_btn:set_bounds(656, height - 150, 196, 112)
	else
		self.prev_btn:set_bounds(table.unpack(self.prev_btn.meta_landscape))
		self.next_btn:set_bounds(table.unpack(self.next_btn.meta_landscape))
	end
	self:layout_confirm()
	clay.menu(self)
end

function M:mouse_scroll(_, y)
	if not self.confirm then Common.mouse_scroll(self, y) end
end

function M:layout_confirm()
	local height = self.view_h or 1080
	self.confirm_y = self.portrait and (height - 600) / 2 or 280
	local x, w, h = self.portrait and 48 or 560, self.portrait and 804 or 800, self.portrait and 600 or 460
	self.confirm_panel = theme.card(x, self.confirm_y, w, h, theme.colors.cream)
	self.confirm_overlay = theme.chunk(self.portrait and 900 or 1920, height, 0xaa243024, 0)
	for i, b in ipairs(self.confirm_buttons or {}) do
		b.confirm_landscape = b.confirm_landscape or { b.x, b.y, b.w, b.h }
		if self.portrait then
			b:set_bounds(84 + (i - 1) * 384, self.confirm_y + 452, 348, 112)
		else
			b:set_bounds(table.unpack(b.confirm_landscape))
		end
	end
end

function M:items()
	local sh = Save.shooting()
	local out = {}
	if self.tab == "plants" then
		for _, root in ipairs(God.roots) do
			out[#out + 1] = {
				icon = God.unit_id(root), kind = "plant", key = root, title = plant_label(root), cost = 100,
				owned = God.plant_unlocked(sh, root),
				desc = route_label(God.first_route(root)),
			}
		end
	elseif self.tab == "routes" then
		for _, path in ipairs(God.routes) do
			local route = God.route_string(path)
			local root = path[1]
			if God.plant_unlocked(sh, root) then
				out[#out + 1] = {
					icon = God.unit_id(path[#path]), kind = "route", key = route, title = route, cost = 50,
					owned = God.route_unlocked(sh, route),
					desc = route_label(path),
				}
			end
		end
	else
		for _, e in ipairs(God.entries) do
			if e.category == "Tactics" and (tonumber(e.tier) or 0) >= 4 then
				out[#out + 1] = {
					kind = "tactic_max", key = e.id, title = e.title or e.id, cost = 300,
					owned = (sh.unlockedTacticMaxEntries or {})[e.id] == true,
					desc = e.description or "",
				}
			end
		end
	end
	return out
end

function M:page_count()
	return math.max(1, math.ceil(#self:items() / PAGE_SIZE))
end

function M:open_confirm(item)
	local sh = Save.shooting()
	local diff = math.max(0, item.cost - (sh.godCoins or 0))
	self.confirm = { item = item, diff = diff }
	local c = self.confirm
	self.confirm_buttons = {
		Button.new {
			x = 760, y = 600, w = 180, h = 64, label = i18n.t "god.confirm",
			on_click = function()
				c.diff = math.max(0, item.cost - Save.god_coins())
				if c.diff > 0 then
					Common.toast(self, i18n.t("god.need_coins", c.diff))
					audio.play "error"
					return
				end
				local ok, cost, reason = Save.god_buy(c.kind or item.kind, item.key)
				if ok then
					Common.toast(self, i18n.t "god.bought")
					audio.play "select"
					self.confirm = nil
					self.confirm_buttons = nil
				else
					if reason == "coins" then
						Common.toast(self, i18n.t("god.need_coins", math.max(0, cost - Save.god_coins())))
					elseif reason == "save" then
						Common.toast(self, "存档失败，已恢复原状态")
					else
						Common.toast(self, "无法购买")
					end
					audio.play "error"
				end
			end,
		},
		Button.new {
			x = 980, y = 600, w = 180, h = 64, label = i18n.t "god.cancel",
			color = theme.colors.mint, on_click = function()
				audio.play "click"
				self.confirm = nil
				self.confirm_buttons = nil
			end,
		},
	}
	self:layout_confirm()
end

function M:row_rect(i)
	if self.portrait then return 48, 416 + (i - 1) * 184, 792, 164 end
	local col, row = (i - 1) % COLS, (i - 1) // COLS
	return 130 + col * 840, 360 + row * 78, 800, 68
end

function M:mouse_move(app, x, y)
	if self.confirm and self.confirm_buttons then
		for _, b in ipairs(self.confirm_buttons) do b:mouse_move(x, y) end
		return
	end
	Common.mouse_move(self, x, y)
	if self.portrait and self.meta_list.drag then
		self.row_drag = self.row_drag or { moved = false }
		self.row_drag.moved = self.meta_list.drag.moved
	end
	if self.next_btn then self.prev_btn:mouse_move(x, y); self.next_btn:mouse_move(x, y) end
end

function M:mouse_button(app, button, state, x, y)
	if self.confirm and self.confirm_buttons then
		for _, b in ipairs(self.confirm_buttons) do
			if b:mouse_button(button, state, x, y) then return end
		end
		return
	end
	if self.prev_btn:mouse_button(button, state, x, y) then
		if self.meta_list then self.meta_list.scroll = 0 end
		return
	end
	if self.next_btn:mouse_button(button, state, x, y) then
		if self.meta_list then self.meta_list.scroll = 0 end
		return
	end
	if self.portrait and button == 0 and state == 1 then self.row_drag = { moved = false, x = x, y = y } end
	if Common.mouse_button(self, button, state, x, y) then return end
	if self.portrait then
		if button ~= 0 or state ~= 0 then return end
		local drag = self.row_drag
		self.row_drag = nil
		if not drag or drag.moved or math.abs(x - drag.x) > 24 or math.abs(y - drag.y) > 24
			or y < self.meta_list.top or y >= self.meta_list.bottom then return end
		y = y + self.meta_list.scroll
	end
	if button == 0 and (state == 1 or self.portrait and state == 0) then
		local items = self:items()
		local start = (self.page - 1) * PAGE_SIZE
		for i = 1, PAGE_SIZE do
			local item = items[start + i]
			if not item then break end
			local rx, ry, rw, rh = self:row_rect(i)
			if x >= rx and x <= rx + rw and y >= ry and y <= ry + rh then
				if item.owned then
					Common.toast(self, i18n.t "god.owned")
				else
					self:open_confirm(item)
					audio.play "select"
				end
				return
			end
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then return end
	if keycode == 256 then
		if self.confirm then
			self.confirm = nil
			self.confirm_buttons = nil
		else
			app:switch "travel"
		end
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	local sh = Save.shooting()
	local total = #God.roots
	local unlocked = 0
	for _, r in ipairs(God.roots) do if God.plant_unlocked(sh, r) then unlocked = unlocked + 1 end end
	Common.frame(self, batch, i18n.t "god.almanac",
		i18n.t("god.coins", sh.godCoins or 0) .. " · " .. i18n.t("god.unlocked", unlocked, total))
	Common.draw_buttons(self, batch, t)
	for key, b in pairs(self.tab_buttons) do
		b.active = self.tab == key
		if self.tab == key and not self.portrait then
			theme.frame(b.x, b.y, b.w, b.h, 0x00000000, 14, { rim = 4, rim_color = 0xff5fbf3a }):draw(batch)
		end
	end
	local items = self:items()
	local pages = math.max(1, math.ceil(#items / PAGE_SIZE))
	if self.page > pages then self.page = pages end
	local start = (self.page - 1) * PAGE_SIZE
	if self.portrait then Common.begin_list(self, batch) end
	for i = 1, PAGE_SIZE do
		local item = items[start + i]
		if not item then break end
		local rx, ry, rw, rh = self:row_rect(i)
		;(item.owned and self.row_owned or self.row_plain):draw(batch, rx, ry)
		if item.icon then
			local pad = self.portrait and 90 or 60
			clay.icon(batch, item.icon, rx + pad/2 + 8, ry + rh/2 - 3, pad-4)
			rx, rw = rx + pad, rw - pad
		end
		if self.portrait then
			text.draw(batch, 4, item.title, rx + 18, ry + 10, rw - 36, 52, c.text_ink, "l")
			text.draw(batch, 8, item.desc, rx + 18, ry + 64, rw - 240, 84, c.text_dim, "l")
			local label = item.owned and i18n.t "god.owned" or i18n.t "god.buy" .. " · " .. item.cost
			text.draw(batch, 4, label, rx + rw - 224, ry + 88, 204, 48, c.text_ink, "r")
			goto next_item
		end
		text.draw(batch, 4, item.title, rx + 18, ry + 3, rw - 220, 30, c.text_ink, "l")
		text.draw(batch, 1, item.desc, rx + 18, ry + 32, rw - 220, 24, c.text_dim, "l")
		local label = item.owned and i18n.t "god.owned" or (("%s · %d"):format(i18n.t "god.buy", item.cost))
		text.draw(batch, 2, label, rx + rw - 190, ry + 18, 170, 32,
			item.owned and c.text_dim or c.text_ink, "r")
		::next_item::
	end
	if self.portrait then Common.end_list(self, batch) end
	if pages > 1 then
		self.prev_btn:draw(batch, t)
		self.next_btn:draw(batch, t)
		text.draw(batch, self.portrait and 4 or 2, ("%d / %d"):format(self.page, pages),
			self.portrait and 48 or 1400, self.portrait and self.view_h - 250 or 910,
			self.portrait and 804 or 320, self.portrait and 48 or 26, c.text_dim)
	end
	if self.confirm then
		self.confirm_overlay:draw(batch, 0, 0)
		local item = self.confirm.item
		self.confirm_panel.draw(batch)
		if self.portrait then
			local y = self.confirm_y
			text.draw(batch, 5, item.title, 84, y + 24, 732, 96, c.text_ink, "l")
			text.draw(batch, 4, item.desc, 84, y + 128, 732, 136, c.text_dim, "l")
			text.draw(batch, 4, i18n.t("god.coins", item.cost), 84, y + 288, 732, 48, c.text_ink, "l")
			if self.confirm.diff > 0 then
				text.draw(batch, 4, i18n.t("god.need_coins", self.confirm.diff), 84, y + 352, 732, 56, c.text_ink, "l")
			end
			for _, b in ipairs(self.confirm_buttons or {}) do b:draw(batch, t) end
			Common.update(self, 1 / 60)
			return
		end
		text.draw(batch, 5, item.title, 600, 310, 720, 50, c.text_ink, "l")
		text.draw(batch, 2, item.desc, 600, 370, 720, 70, c.text_dim, "l")
		text.draw(batch, 4, ("价格：%d 诸神币"):format(item.cost), 600, 460, 720, 34, c.text_ink, "l")
		if self.confirm.diff > 0 then
			text.draw(batch, 2, i18n.t("god.need_coins", self.confirm.diff),
				600, 500, 720, 30, 0xffff4444, "l")
		end
		for _, b in ipairs(self.confirm_buttons or {}) do b:draw(batch, t) end
	end
	if self.toast and self.toast_t > 0 then
		-- 竖版面板底边在 view_h-190，按钮从 view_h-150 开始：提示只能落在两者之间的
		-- 绿色带上，所以用浅色字，不能再压到面板里的页码上。
		if self.portrait then
			text.draw(batch, 4, self.toast, 48, self.view_h - 190, 804, 40, c.text_cream)
		else
			text.draw(batch, 4, self.toast, 0, 980, 1920, 40, c.text_ink)
		end
	end
	Common.update(self, 1 / 60)
end

return M
