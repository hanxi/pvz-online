-- 禅境花园：2×3 花盆，浇水/施肥/除草/收获，状态存 Save.garden。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Save = require "src.save"
local Garden = require "src.meta.garden"
local Achievements = require "src.data.achievements"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }

local POT_W, POT_H, GAP = 340, 220, 24
local GRID_X, GRID_Y = 220, 300
local COLS = 3

local function pot_at(x, y)
	local col = math.floor((x - GRID_X) / (POT_W + GAP)) + 1
	local row = math.floor((y - GRID_Y) / (POT_H + GAP)) + 1
	if col < 1 or col > COLS or row < 1 or row > 2 then
		return nil
	end
	return (row - 1) * COLS + col
end

function M:enter(app)
	Common.setup(self)
	self.pots = Garden.load()
	self.selected = 1
	self.buttons = {}
	self.toast = nil
	self.toast_t = 0
	self.save_t = 0
	self.pot_bg = theme.chunk(POT_W, POT_H, theme.colors.cream_hi, 20)
	self.pot_sel = theme.chunk(POT_W, POT_H, theme.colors.mint_hi, 20)
	-- 每条成长条只造一次：帧里只挑 100 档里的某一档，不重建几何。
	self.growth_bar = theme.bar(POT_W - 32, 16, {
		track = theme.colors.mint_lo,
		fill = theme.colors.lime,
	})

	local actions = {
		{ i18n.t "garden.water", function()
			return Garden.water(self.pots, self.selected)
		end },
		{ i18n.t "garden.fertilize", function()
			return Garden.fertilize(self.pots, self.selected)
		end },
		{ i18n.t "garden.weed", function()
			return Garden.weed(self.pots, self.selected)
		end },
		{ i18n.t "garden.harvest", function()
			local ok = Garden.harvest(self.pots, self.selected)
			if ok then
				Achievements.refresh()
			end
			return ok
		end },
	}
	for i, action in ipairs(actions) do
		self.buttons[#self.buttons + 1] = Button.new {
			x = 1420,
			y = 330 + (i - 1) * 100,
			w = 300,
			h = 68,
			label = action[1],
			color = i == 4 and theme.colors.yellow or theme.colors.lime,
			on_click = function()
				local ok, err = action[2]()
				if not ok and err then
					Common.toast(self, err)
				end
				Garden.save(self.pots)
			end,
		}
	end
	Common.back(self, app, "main_menu")
	self:relayout(app)
end

function M:relayout(app)
	Common.relayout(self, app, 800)
	if self.portrait then
		for i = 1, 4 do
			self.buttons[i]:set_bounds(48 + ((i - 1) % 2) * 408,
				self.view_h - 456 + ((i - 1) // 2) * 124, 384, 112)
		end
	end
end

function M:mouse_move(app, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	if Common.mouse_button(self, button, state, x, y) then
		return
	end
	if button == 0 and state == 1 then
		local index
		if self.portrait then
			local col = math.floor((x - 48) / 408)
			local row = math.floor((y - 272) / 256)
			if col >= 0 and col < 2 and row >= 0 and row < 3
				and (x - 48) % 408 < 384 and (y - 272) % 256 < POT_H * 384 / POT_W then
				index = row * 2 + col + 1
			end
		else
			index = pot_at(x, y)
		end
		if index then
			self.selected = index
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then
		Garden.save(self.pots)
		app:switch "main_menu"
	elseif keycode >= 49 and keycode <= 54 then
		self.selected = keycode - 48
	end
end

function M:leave(app)
	Garden.save(self.pots)
end

function M:frame(app, t)
	Garden.tick(self.pots, 1 / 60)
	self.save_t = self.save_t + 1 / 60
	if self.save_t >= 5 then
		self.save_t = 0
		Garden.save(self.pots)
	end

	Common.frame(self, app.batch, i18n.t "menu.garden",
		i18n.t("meta.coins", Save.coins()) .. " · " .. i18n.t("meta.back"))
	Common.draw_buttons(self, app.batch, t)
	local c = theme.colors
	for i, pot in ipairs(self.pots) do
		local col = (i - 1) % COLS
		local row = math.floor((i - 1) / COLS)
		local x = GRID_X + col * (POT_W + GAP)
		local y = GRID_Y + row * (POT_H + GAP)
		if self.portrait then
			x, y = 48 + ((i - 1) % 2) * 408, 272 + ((i - 1) // 2) * 256
			app.batch:layer(384 / POT_W, x, y)
			x, y = 0, 0
		end
		local selected = self.selected == i
		;(selected and self.pot_sel or self.pot_bg):draw(app.batch, x, y)
		text.draw(app.batch, 2, ("#%d %s"):format(i, pot.kind or i18n.t "meta.empty"),
			x + 16, y + 12, POT_W - 32, 34, c.text_ink, "l")
		local growth = ("%d / %d"):format(pot.growth or 0, Garden.FULL)
		text.draw(app.batch, 2, growth, x + 16, y + 60, POT_W - 32, 30, c.text_dim, "l")
		self.growth_bar:draw(app.batch, x + 16, y + 100, (pot.growth or 0) / Garden.FULL, true)
		if pot.weed then
			text.draw(app.batch, 5, i18n.t "garden.weed_mark", x + 16, y + 130, POT_W - 32, 40, c.text_ink)
		elseif pot.growth >= Garden.FULL then
			text.draw(app.batch, 5, i18n.t "garden.full", x + 16, y + 130, POT_W - 32, 40, c.text_ink)
		end
		if self.portrait then app.batch:layer() end
	end
	if self.toast and self.toast_t > 0 then
		text.draw(app.batch, self.portrait and 8 or 4, self.toast, 0,
			self.portrait and self.view_h - 312 or 930, self.portrait and 900 or 1920, 50, c.text_ink)
	end
	Common.update(self, 1 / 60)
end

return M
