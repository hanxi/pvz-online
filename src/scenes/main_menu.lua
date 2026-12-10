-- 主菜单：背景 + 标题 + 冒险/图鉴/退出。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local Button = require "src.ui.button"
local sprites = require "src.view.sprites"
local audio = require "src.audio.audio"
local data = require "src.data.index"
local Save = require "src.save"

local M = {}

local function draw_background(batch)
	local sprite = sprites.get "menu_bg"
	if not sprite then
		batch:add(quad.quad(config.design.w, config.design.h, config.colors.bg), 0, 0)
		return
	end
	local sw, sh = sprites.size "menu_bg"
	local s = math.max(config.design.w / sw, config.design.h / sh)
	batch:layer(s, (config.design.w - sw * s) / 2, (config.design.h - sh * s) / 2)
	batch:add(sprite, 0, 0)
	batch:layer()
end

function M:enter(app)
	local bw, bh = 460, 92
	local bx = (config.design.w - bw) / 2

	self.buttons = {
		Button.new {
			x = bx,
			y = 620,
			w = bw,
			h = bh,
			label = "开始游戏",
			on_click = function()
				audio.play "click"
				app:switch "level_select"
			end,
		},
		Button.new {
			x = bx,
			y = 740,
			w = bw,
			h = bh,
			label = "继续上次",
			on_click = function()
				audio.play "click"
				local last = Save.last_stage()
				if last then
					app:switch("battle", { stage_id = last })
				else
					self.toast = "还没有游玩记录，先去选关吧"
				end
			end,
		},
		Button.new {
			x = bx,
			y = 860,
			w = bw,
			h = bh,
			label = "退出",
			color = 0xff5a2b2b,
			hover = 0xff7a3a3a,
			press = 0xff3f1d1d,
			on_click = function()
				require("soluna.app").quit()
			end,
		},
	}

	self.stats = ("关卡 %d · 已通关 %d · 植物 %d · 僵尸 %d"):format(
		data.stage_count(), Save.cleared_count(), data.plant_count(), data.zombie_count())
	self.toast = nil
end

function M:mouse_move(app, x, y)
	for _, b in ipairs(self.buttons) do
		b:mouse_move(x, y)
	end
end

function M:mouse_button(app, button, state, x, y)
	for _, b in ipairs(self.buttons) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then -- ESC
		require("soluna.app").quit()
	elseif keycode == 257 or keycode == 32 then -- Enter / Space
		audio.play "click"
		app:switch "level_select"
	end
end

function M:frame(app, t)
	local batch = app.batch
	draw_background(batch)

	-- 顶部标题带
	batch:add(quad.quad(config.design.w, 200, 0x66000000), 0, 0)
	text.draw(batch, 3, "植物大战僵尸", 0, 190, config.design.w, 170)
	text.draw(batch, 2, "Soluna Lua 版 · 297 关 · 客户端真值数据", 0, 340, config.design.w, 50)

	for _, b in ipairs(self.buttons) do
		b:draw(batch)
	end

	-- 底部数据统计（验证 gen/data 管线）
	batch:add(quad.quad(config.design.w, 90, 0x99000000), 0, config.design.h - 90)
	text.draw(batch, 2, self.stats, 0, config.design.h - 78, config.design.w, 40)
	text.draw(batch, 2, "assets / data 快照 · 构建期转码 · 字体注册表", 0, config.design.h - 40, config.design.w, 30)

	if self.toast then
		text.draw(batch, 4, self.toast, 0, 540, config.design.w, 60)
	end
end

return M