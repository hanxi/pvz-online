-- 果园试玩关的软陶控件。只在布局时构造图元，绘制时复用同一组 SDF。
local theme = require "src.ui.theme"
local M = {}

-- 外缘、底边、亮边、面色。左上方入光，底边比亮边厚。
local colors = {
	wood = { 0xff592e20, 0xff874123, 0xffffc278, 0xffc67940 },
	cream = { 0xff773d25, 0xffcf8841, 0xfffff6d2, 0xffffdf9e },
	leaf = { 0xff32472b, 0xff477534, 0xffddf790, 0xff9dcc55 },
	honey = { 0xff91491b, 0xffdc7b19, 0xffffec96, 0xffffbe39 },
	berry = { 0xff832f22, 0xffb94428, 0xffffa572, 0xffff926a },
	moss = { 0xff293e28, 0xff365227, 0xff96bb55, 0xff587d39 },
}

local function group()
	local pieces = {}
	local function put(x, y, w, h, color, r)
		pieces[#pieces + 1] = { theme.chunk(w, h, color, r), x, y }
	end
	local function draw(_, batch, x, y)
		for _, p in ipairs(pieces) do p[1]:draw(batch, x + p[2], y + p[3]) end
	end
	return { draw = draw }, put
end

function M.tile(w, h, kind, radius)
	local obj, put = group()
	local p = colors[kind]
	local r = math.min(radius or 26, w/2, h/2)
	local d = math.min(10, math.max(3, math.floor(h/10)))
	local edge = math.min(3, math.ceil(d/3))
	put(0, d*.65, w, h, 0x50331d0d, r)
	put(0, 0, w, h, p[1], r)
	put(edge, edge, w-2*edge, h-2*edge, p[2], r-edge)
	put(edge, edge, w-2*edge, h-d-edge, p[3], r-edge)
	put(edge+2, edge+d*.48, w-2*edge-4, h-d-edge-d*.48, p[4], r-edge-1)
	if h >= 44 then
		-- 半透明内圈让明暗过渡更柔和，不依赖屏幕像素或外部贴图。
		for i = 1, 3 do
			local k = edge + 2 + i * d*.24
			put(k, k, w-2*k, h-d-2*k, 0x0cfff5ca, math.max(2, r-k))
		end
		put(r*.75, edge+d*.6, math.min(w*.18, 52), d*.54, 0x6fffffe1, d)
		put(w-r-5, h-d-10, 6, 5, 0x263a1e10, 3)
	end
	obj.w, obj.h = w, h
	return obj
end

function M.fixed(x, y, w, h, kind, r)
	local tile = M.tile(w, h, kind, r)
	return { draw = function(_, batch) tile:draw(batch, x, y) end }
end

function M.panel(x, y, w, h)
	local tile = M.tile(w, h, "wood", 42)
	return { draw = function(batch) tile:draw(batch, x, y) end }
end

function M.button(b, kind)
	b.rim = theme.chunk(b.w+2, b.h+2, 0x00ffffff, 30)
	b.base = M.tile(b.w, b.h, kind, 34)
	b.hover_s = M.tile(b.w, b.h, "honey", 34)
	b.press_s = M.tile(b.w, b.h, "honey", 34)
	b.active_s = M.tile(b.w, b.h, "moss", 34)
	b.text_color = "462712"
end

function M.meter(w, h)
	return theme.bar(w, h, { track = 0xff562f21, fill = 0xffc3e86a,
		rim_color = 0xffecad64, inset = 3, rim = 3 })
end

-- 竖屏边框和工具行的雏菊印花。
local function flower()
	local obj, put = group()
	for i = 0, 4 do
		local a = i*math.pi*.4 - math.pi*.5
		local x, y = 14*math.cos(a)-10, 14*math.sin(a)-10
		put(x, y+3, 20, 20, 0x77472814, 10)
		put(x, y, 20, 20, 0xffffefbb, 10)
	end
	put(-10, -8, 20, 20, 0xffbb5b19, 10)
	put(-10, -11, 20, 20, 0xffffba33, 10)
	put(-5, -7, 7, 5, 0xfffff1a9, 3)
	return obj
end

function M.backdrop(h, top)
	local bg = theme.chunk(900, h, 0xff365733, 0)
	local frame = M.tile(858, top-208, "moss", 40)
	local rail = M.tile(828, 82, "wood", 36)
	local daisy = flower()
	return { draw = function(batch)
		bg:draw(batch, 0, 0)
		frame:draw(batch, 21, 180)
		rail:draw(batch, 36, 184)
		daisy:draw(batch, 95, 222)
		daisy:draw(batch, 805, 222)
	end }
end

function M.bank(top)
	local board = M.panel(36, top, 828, 428)
	local groove = theme.chunk(778, 6, 0x85532916, 3)
	local daisy = flower()
	return { draw = function(batch)
		board.draw(batch)
		groove:draw(batch, 61, top+286)
		daisy:draw(batch, 450, top+354)
	end }
end

-- 场景重排后按实际触控区重建矢量外观，不改变按钮命中范围。
function M.menu(scene, view_h)
	local sprites = require "src.view.sprites"
	if not sprites.known("fx_joint_stem") then return end
	local h = math.ceil(view_h or scene.view_h or 1080)
	local w = scene.portrait and 900 or 1920
	local moss = theme.full_width_band(h + 2200, 0xff35502a)
	local grass = M.tile(w-24, h-36, "moss", 48)
	local daisy = flower()
	scene.backdrop = { draw = function(batch)
		moss(batch, -1100)
		grass:draw(batch, 12, 14)
		if not scene.portrait then
			for dx = 42, w-42, w-84 do
				daisy:draw(batch, dx, 246)
				daisy:draw(batch, dx, h-208)
			end
		end
	end }
	if scene.header then
		local band = theme.full_width_band(104, 0xff56301f)
		local trim = theme.full_width_band(5, 0xffeca951)
		scene.header = { draw = function(batch)
			band(batch, 0)
			trim(batch, 99)
		end }
	end
	for _, b in ipairs(scene.all_buttons or scene.buttons) do
		M.button(b, b == scene.back_button and "berry" or b == scene.start_btn and "leaf" or "cream")
	end
	if scene.card then
		local x, y, w, h = 92, 176, 1736, 760
		if scene.portrait then x, y, w, h = 36, 220, 828, scene.view_h - 410 end
		local rim, face = M.panel(x, y, w, h), M.tile(w-24, h-24, "cream", 34)
		scene.card = { draw = function(batch)
			rim.draw(batch)
			face:draw(batch, x+12, y+10)
		end }
	end
end

function M.icon(batch, name, x, y, size)
	local sprites = require "src.view.sprites"
	local id = sprites.get(name)
	if not id then return end
	local w, h = sprites.size(name)
	batch:layer(size / math.max(w, h), x, y)
	batch:add(id, -w/2, -h/2)
	batch:layer()
end

return M
