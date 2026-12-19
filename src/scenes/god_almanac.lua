-- 诸神图鉴：基础植物 100 币 / 升级路线 50 币 / 战术满阶 300 币。
local God = require "src.modes.god"
local Save = require "src.save"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local audio = require "src.audio.audio"
local Common = require "src.scenes.meta_common"

local M = {}
local PAGE_SIZE = 12
local COLS = 2
local ROWS = 6

local function plant_label(name)
	local st = God.plant_stat(name)
	return (st and st.name) or name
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
	audio.music "menu"
end

function M:items()
	local sh = Save.shooting()
	local out = {}
	if self.tab == "plants" then
		for _, root in ipairs(God.roots) do
			out[#out + 1] = {
				kind = "plant", key = root, title = plant_label(root), cost = 100,
				owned = God.plant_unlocked(sh, root),
				desc = table.concat(God.first_route(root), " > "),
			}
		end
	elseif self.tab == "routes" then
		for _, path in ipairs(God.routes) do
			local route = God.route_string(path)
			local root = path[1]
			if God.plant_unlocked(sh, root) then
				out[#out + 1] = {
					kind = "route", key = route, title = route, cost = 50,
					owned = God.route_unlocked(sh, route),
					desc = table.concat(path, " > "),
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
end

function M:row_rect(i)
	local col, row = (i - 1) % COLS, (i - 1) // COLS
	return 130 + col * 840, 360 + row * 78, 800, 68
end

function M:mouse_move(app, x, y)
	if self.confirm and self.confirm_buttons then
		for _, b in ipairs(self.confirm_buttons) do b:mouse_move(x, y) end
		return
	end
	Common.mouse_move(self, x, y)
	if self.next_btn then self.prev_btn:mouse_move(x, y); self.next_btn:mouse_move(x, y) end
end

function M:mouse_button(app, button, state, x, y)
	if self.confirm and self.confirm_buttons then
		for _, b in ipairs(self.confirm_buttons) do
			if b:mouse_button(button, state, x, y) then return end
		end
		return
	end
	if Common.mouse_button(self, button, state, x, y) then return end
	if button == 0 and state == 1 then
		if self.prev_btn:mouse_button(button, state, x, y) then return end
		if self.next_btn:mouse_button(button, state, x, y) then return end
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
		if self.tab == key then
			theme.frame(b.x, b.y, b.w, b.h, 0x00000000, 14, { rim = 4, rim_color = 0xff5fbf3a }):draw(batch)
		end
	end
	local items = self:items()
	local pages = math.max(1, math.ceil(#items / PAGE_SIZE))
	if self.page > pages then self.page = pages end
	local start = (self.page - 1) * PAGE_SIZE
	for i = 1, PAGE_SIZE do
		local item = items[start + i]
		if not item then break end
		local rx, ry, rw, rh = self:row_rect(i)
		theme.chunk(rw, rh, item.owned and 0xffdfe8d0 or 0xfff8efd8, 14):draw(batch, rx, ry)
		text.draw(batch, 4, item.title, rx + 18, ry + 6, rw - 220, 30, c.text_ink, "l")
		text.draw(batch, 1, item.desc, rx + 18, ry + 38, rw - 220, 24, c.text_dim, "l")
		local label = item.owned and i18n.t "god.owned" or (("%s · %d"):format(i18n.t "god.buy", item.cost))
		text.draw(batch, 2, label, rx + rw - 190, ry + 18, 170, 32,
			item.owned and c.text_dim or c.text_ink, "r")
	end
	if pages > 1 then
		self.prev_btn:draw(batch, t)
		self.next_btn:draw(batch, t)
		text.draw(batch, 2, ("%d / %d"):format(self.page, pages), 1400, 910, 320, 26, c.text_dim)
	end
	if self.confirm then
		theme.chunk(1920, 1080, 0xaa1b0c08, 0):draw(batch, 0, 0)
		local item = self.confirm.item
		theme.card(560, 280, 800, 460, 0xfff8efd8, 4).draw(batch)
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
		text.draw(batch, 4, self.toast, 0, 980, 1920, 40, c.text_ink)
	end
	Common.update(self, 1 / 60)
end

return M
