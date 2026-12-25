-- 文字链接：一行墨色文字，点开交给系统浏览器打开。
--
-- 为什么不用按钮：链接就是「一句话」，套上描边、投影和药丸底之后既重又长，
-- 和它旁边真正需要点按的控件（语言、静音、返回）抢注意力。
-- 也不挂 ↗ 箭头：它所在的行标题已经写了「相关链接」，箭头只是重复一遍，
-- 还平白把行拉长（中文 220px -> 247px）；代价是静止时没有可点提示，靠下面两层补：
--   * 悬停：文字下垫一条青柠高亮，像马克笔划过一行字（青柠只当底，墨字压上去 8.8:1）；
--     光标同时换成手型（由场景调 src/platform.lua 的 set_cursor）。
--   * 按下：文字下沉 1px，松手在字上才触发。
-- 高亮宽度按实际字宽量（src/ui/text.lua 的 measure），换语言自动重算；
-- 形状按宽度缓存在 self.shapes 里，帧里不新建（见 theme.lua 的圆角约定）。
local theme = require "src.ui.theme"
local text = require "src.ui.text"
local Touch = require "src.ui.touch"

local Link = {}
Link.__index = Link

local PAD_X = 9      -- 高亮条左右各探出多少
local HL_H = 34      -- 高亮条高度：比 22px 的字高出一圈，字落在条中间
local HL_DY = -4     -- 高亮条相对文字顶边的偏移
local TEXT_H = 30    -- 文字绘制框高（style 8 = 22px）

function Link.new(opts)
	return setmetatable({
		x = opts.x or 0,
		y = opts.y or 0,
		style = opts.style or 8,
		text_display = opts.text or "",
		on_click = opts.on_click,
		-- 拿不到字宽时（宿主单测、字体未就绪）的兜底宽度
		fallback_w = opts.w or 240,
		hover = false,
		pressed = false,
		shapes = {},
		width = nil,
		measured_for = nil,
	}, Link)
end

-- 重排：位置与兜底宽度一起改（width_px 量不到字宽时用 fallback_w），
-- 顺便清掉量过的缓存，下一帧按新位置重新量一次。
function Link:set_bounds(x, y, w)
	self.x, self.y, self.fallback_w = x, y, w
	self.measured_for, self.width = nil, nil
	self.hover, self.pressed = false, false
end

-- 显示宽度：文案或语言变了才重新量；量不到（字体未就绪 / 宿主替身）
-- 先用兜底宽度，下一帧再试，别把兜底值当成量过的结果钉死。
function Link:width_px()
	if self.measured_for ~= self.text_display then
		local w = text.measure(self.style, self.text_display)
		if w then
			self.measured_for = self.text_display
			self.width = w
		else
			self.width = self.fallback_w
		end
	end
	return self.width
end

-- 命中区 = 高亮条：文字只占 34 设计像素高，按屏幕逻辑像素验收时要长到触达兜底
--（src/ui/touch.lua），悬停高亮跟命中区同尺寸，看得见的和点得到的一致。
function Link:hit_rect()
	local h = Touch.height(HL_H)
	local top = self.y + HL_DY + (HL_H - h) / 2
	return self.x - PAD_X, top, self:width_px() + PAD_X * 2, h
end

function Link:contains(x, y)
	local rx, ry, rw, rh = self:hit_rect()
	return x >= rx and x < rx + rw and y >= ry and y < ry + rh
end

function Link:mouse_move(x, y)
	self.hover = self:contains(x, y)
end

function Link:mouse_button(button, state, x, y)
	if button ~= 0 then
		return false
	end
	if state == 1 then
		self.pressed = self:contains(x, y)
		return self.pressed
	end
	local hit = self.pressed and self:contains(x, y)
	self.pressed = false
	if hit and self.on_click then
		self.on_click()
	end
	return hit
end

function Link:draw(batch)
	local w = self:width_px()
	local lift = self.pressed and 1 or 0
	if self.hover then
		local _, top, _, h = self:hit_rect()
		local shape = self.shapes[w .. "x" .. h]
		if not shape then
			shape = theme.pill(w + PAD_X * 2, h, theme.colors.lime)
			self.shapes[w .. "x" .. h] = shape
		end
		shape:draw(batch, self.x - PAD_X, top + lift)
	end
	-- 宽度多给 8px：量出来的行宽是该行字面的宽度，换行判定别卡在边界上
	text.draw(batch, self.style, self.text_display, self.x, self.y + lift,
		math.floor(w + 0.5) + 8, TEXT_H, theme.colors.text_ink, "l")
end

return Link
