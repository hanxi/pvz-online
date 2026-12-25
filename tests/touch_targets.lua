-- 竖版/横版触达尺寸门禁：Spec 要求触达区按实际屏幕逻辑像素验收，至少 44、优先 48。
--
-- 版式里的尺寸是按设计画布写的，窗口变小整张画面等比缩小：
-- 360×800 竖版 scale=0.4（120 设计像素 = 48 CSS px），1280×720 横版 scale=0.667
-- （66 设计像素 = 44 CSS px）。src/ui/touch.lua 的 Touch.min 会在构造/重排时把
-- 按钮、滑条、链接的命中区加到位，这里按屏幕逻辑像素实测，并同时要求：
--   1. 每个可见触达区的短边都不小于要求的逻辑像素；
--   2. 触达区之间不重叠（长出来的部分不能压到邻居，否则就是误触）。
-- 列表项按列表视口裁剪后再比重叠：滚动列表里画在视口外的行点不到，不算遮挡。
package.path = "./?.lua;" .. package.path
local failures = 0
local function check(name, ok, detail)
	if ok then
		print("  ok    " .. name)
	else
		failures = failures + 1
		print("  FAIL  " .. name .. " " .. tostring(detail or ""))
	end
end

local Save = require "src.save"
Save.data = { settings = { display_mode = "portrait" } }
Save.save = function() return true end
Save.clear_progress()

local atlas = require "gen.data.atlas"
local names, ids, next_id = {}, {}, 0
local function sprite_id(name)
	if not ids[name] then
		next_id = next_id + 1
		ids[name] = next_id
		names[next_id] = name
	end
	return ids[name]
end
local sprites = { epoch = 0 }
function sprites.get(name)
	if name and (atlas[name] or name:match("^p%d+$")) then return sprite_id(name) end
end
function sprites.known(name) return atlas[name] ~= nil end
function sprites.size(name)
	local info = atlas[name]
	return info and info.w or 100, info and info.h or 100
end
local bundle = setmetatable({}, { __index = function(_, name) return sprite_id(name) end })
function sprites.bundle() return bundle end
function sprites.load() return true end
package.loaded["src.view.sprites"] = sprites
package.loaded["soluna"] = { platform = "wasm", set_mouse_cursor = function() end }
package.loaded["soluna.material.quad"] = { quad = function(w, h, c) return { w = w, h = h, c = c } end }
package.loaded["soluna.material.clip"] = { rect = function(w, h) return { clip = true, w = w, h = h } end }
package.loaded["src.ui.text"] = {
	draw = function(_, _, label)
		assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不接受空文案")
		assert(label ~= "app.meta", "不能把内部文案键画给玩家")
	end,
	clear = function() end, init = function() end, measure = function() return nil end,
}
package.loaded["ext.material.sdf_rrect"] = { rrect = function() return "rrect" end }
package.loaded["ext.material.perspective_quad"] = { supports_brightness = true,
	sprite = function(id) return { sprite = id } end }
package.loaded["src.audio.audio"] = { play = function() end, music = function() end,
	battle_music = function() end, stop_music = function() end }
package.loaded["src.boot.assets"] = { enabled = false, tick = function() end,
	gate = function() end, level_need = function() end, hub_need = function() end }

local batch = { layer = function() end, add = function() end }
local App = require "src.app"
local Button = require "src.ui.button"
local Slider = require "src.ui.slider"
local Link = require "src.ui.link"
local Touch = require "src.ui.touch"
local Metrics = require "src.view.portrait_metrics"

local SCENES = { "main_menu", "level_select", "settings", "almanac", "shop", "garden", "achievements",
	"god_select", "god_almanac", "seed_select", "travel", "match", "battle" }
local PARAMS = {
	battle = { stage_id = 100093, skip_tips = true },
	settings = { return_to = "main_menu" },
}

-- 遍历场景对象里的可点控件（Button / Slider / Link）；跳过世界状态这类与界面无关的大表。
local SKIP = { world = true, level = true, actors = true, board = true, rules = true,
	app = true, batch = true, canvas = true, world_view = true, projection = true }
local KINDS = { [Button] = "button", [Slider] = "slider", [Link] = "link" }
local function collect(node, path, depth, seen, out)
	if depth > 8 or type(node) ~= "table" or seen[node] then return end
	seen[node] = true
	local kind = KINDS[getmetatable(node)]
	if kind then
		out[#out + 1] = { path = path, b = node, kind = kind }
		return
	end
	for k, v in pairs(node) do
		if type(v) == "table" and not SKIP[k] then
			collect(v, path .. "." .. tostring(k), depth + 1, seen, out)
		end
	end
end

-- 当前状态下真的会被点到的控件：优先用场景自己的可见按钮列表（隐藏按钮不算），
-- 滑条与链接不在那个列表里，始终计入。
local function visible_of(scene, all)
	local list
	if type(scene.visible_buttons) == "function" then
		local ok, got = pcall(scene.visible_buttons, scene)
		if ok and type(got) == "table" then list = got end
	elseif type(scene.buttons) == "table" then
		list = scene.buttons
	end
	if not list then return all end
	local set = {}
	for _, b in ipairs(list) do set[b] = true end
	local out, kept = {}, 0
	for _, e in ipairs(all) do
		if e.kind ~= "button" or set[e.b] then
			out[#out + 1] = e
			if e.kind == "button" then kept = kept + 1 end
		end
	end
	return kept > 0 and out or all
end

local function audit(tag, width, height, mode, min_css)
	Save.data.settings.display_mode = mode
	local app = App.new { batch = batch, width = width, height = height }
	local dw, dh, scale = 0, 0, 0
	local covered, worst, worst_path, overlaps, targets, cell_hits = 0, math.huge, "", 0, 0, 0
	for _, name in ipairs(SCENES) do
		local def = require("src.scenes." .. name)
		local ok, err = pcall(function()
			local scene = app:switch(name, PARAMS[name])
			if scale == 0 then
				-- 设计视口在 enter 时才定（configure_canvas），必须等第一次进场景后再读。
				dw, dh, scale = app.canvas.dw, app.canvas.dh, app.canvas.scale
			end
			local all = {}
			collect(scene, name, 0, {}, all)
			assert(#all > 0, name .. " 没找到任何可点控件")
			-- 横版战斗 HUD 的命中框不是 Button（暂停 / 工具 / 卡），按 Hud:touch_boxes 单独取；
			-- 竖版走 portrait_hud 的 Button，那套已经在 collect 里。
			local hud = scene.hud
			if hud and type(hud.touch_boxes) == "function" and not scene.portrait_view then
				local ok_boxes, boxes = pcall(hud.touch_boxes, hud, scene.world)
				if ok_boxes and type(boxes) == "table" then
					for _, entry in ipairs(boxes) do
						local hx, hy, hw, hh = hud:hit_box_of(entry.box)
						all[#all + 1] = { path = name .. ".hud." .. tostring(entry.key), kind = "hud",
							rect = { x = hx, y = hy, w = hw, h = hh }, label = tostring(entry.key) }
					end
				end
			end
			local list = visible_of(scene, all)
			local mlist = scene.meta_list
			-- 命中区按屏幕坐标算：列表项被列表视口裁掉的部分点不到，完全在画布外的控件也点不到。
			local function rect_of(e)
				local b = e.b
				local x, y, w, h
				if e.kind == "hud" then
					x, y, w, h = e.rect.x, e.rect.y, e.rect.w, e.rect.h
				elseif e.kind == "slider" then
					local pad = Touch.pad(b.h, b.hit_pad)
					x, y, w, h = b.x, b.y - pad, b.w, b.h + pad * 2
				elseif e.kind == "link" then
					x, y, w, h = b:hit_rect()
				else
					x, y, w, h = b.x, b.y, b.w, b.h
				end
				if mlist and b and b.scroll_item then
					local top = math.max(y, mlist.top)
					local bottom = math.min(y + h, mlist.bottom)
					if bottom <= top then return nil end
					y, h = top, bottom - top
				end
				if x + w <= 0 or y + h <= 0 or x >= dw or y >= dh then return nil end
				return x, y, w, h
			end
			local rects = {}
			for _, e in ipairs(list) do
				-- 短边按未裁剪的命中区量：滚动列表里只露出一半的行也得够大
				local b = e.b
				local sw, sh
				if e.kind == "hud" then
					sw, sh = e.rect.w, e.rect.h
				elseif e.kind == "slider" then
					local pad = Touch.pad(b.h, b.hit_pad)
					sw, sh = b.w, b.h + pad * 2
				elseif e.kind == "link" then
					local _, _, rw, rh = b:hit_rect()
					sw, sh = rw, rh
				else
					sw, sh = b.w, b.h
				end
				local m = math.min(sw, sh) * scale
				if m < worst then worst, worst_path = m, e.path end
				local x, y, w, h = rect_of(e)
				if x then
					rects[#rects + 1] = { x = x, y = y, w = w, h = h, path = e.path,
						label = tostring(e.label or (b and (b.label or b.text_display)) or "") }
				end
			end
			targets = targets + #list
			print(("    %s / %s：%d 个触达区"):format(tag, name, #list))
			-- 横版 HUD 的命中框长到 44 逻辑像素后不能压到棋盘格子，否则会抢掉种植点击
			local board = scene.board
			if board and type(board.cell_rect) == "function" then
				for _, r in ipairs(rects) do
					if r.path:find("%.hud%.") then
						for row = 1, board.rows do
							for col = 1, board.cols do
								local cx, cy, cw, ch = board:cell_rect(col, row)
								if r.x < cx + cw - 0.5 and cx < r.x + r.w - 0.5
									and r.y < cy + ch - 0.5 and cy < r.y + r.h - 0.5 then
									cell_hits = cell_hits + 1
									if cell_hits <= 3 then
										print(("    压格：%s（%s）↔ 第 %d 行第 %d 列")
											:format(r.path, r.label, row, col))
									end
								end
							end
						end
					end
				end
			end
			for i = 1, #rects do
				for j = i + 1, #rects do
					local a, b = rects[i], rects[j]
					if a.x < b.x + b.w - 0.5 and b.x < a.x + a.w - 0.5
						and a.y < b.y + b.h - 0.5 and b.y < a.y + a.h - 0.5 then
						overlaps = overlaps + 1
						if overlaps <= 3 then
							print(("    重叠：%s（%s）↔ %s（%s）")
								:format(a.path, a.label, b.path, b.label))
						end
					end
				end
			end
			covered = covered + 1
		end)
		if not ok then check(("%s：%s 控件可遍历"):format(tag, name), false, err) end
	end
	check(("%s：%d×%d scale=%.4f（%d CSS px = %.0f 设计像素）")
		:format(tag, width, height, scale, min_css, min_css / scale), scale > 0)
	print(("    %s 最窄触达区：%s = %.1f CSS px"):format(tag, worst_path, worst))
	check(("%s：覆盖全部 %d 个场景（%d 个触达区）"):format(tag, #SCENES, targets), covered == #SCENES, covered)
	check(("%s：全部可见触达区不小于 %d CSS px"):format(tag, min_css), worst >= min_css - 0.01,
		("最窄 %s = %.1f CSS px"):format(worst_path, worst))
	check(("%s：触达区之间不重叠"):format(tag), overlaps == 0, overlaps .. " 对")
	check(("%s：横版 HUD 命中区不压棋盘格子"):format(tag), cell_hits == 0, cell_hits .. " 处")
	return app
end

-- 竖版按 Spec 的优先值 48 验收（最窄必测视口 360×800，scale=0.4）。
local app = audit("竖版 360×800", 360, 800, "portrait", 48)
check("360×800 竖版 scale 为 0.4", math.abs(app.canvas.scale - 0.4) < 1e-9)
local dw, dh = Metrics.design(app.canvas.w, app.canvas.h)
check("竖版设计画布 900×clamp(1600,2160)", dw == 900 and dh >= 1600 and dh <= 2160, ("%dx%d"):format(dw, dh))

-- 横版按硬指标 44 验收（Spec 的横屏检查视口 1280×720，scale=0.667）。
audit("横版 1280×720", 1280, 720, "landscape", 44)

-- 手机横版（800×360）不在 Spec 的验收视口内：1920×1080 的设计画布在这里只有 scale 0.333，
-- 44 逻辑像素要 132 设计像素，版式排不下，兜底按上限 66 封顶（src/app.lua 的 TOUCH_CAP_*）。
-- 这里只要求仍然可操作（触达区不重叠），并把实际达到的尺寸打出来，不假装满足 44。
audit("横版手机 800×360", 800, 360, "landscape", 0)

-- 屋顶棋盘上沿只有 144：横版 HUD 的命中框必须排在这条线之上，否则会抢掉第 1 行格子的点击
--（src/ui/hud.lua 的工具两排与 hit_box）。这一关不一定带锤子/金币，所以把四个工具都强制算上：
-- 它们是最紧的一排（下排 78..144）。
local function hud_vs_cells(tag, width, height, stage_id)
	Save.data.settings.display_mode = "landscape"
	local app = App.new { batch = batch, width = width, height = height }
	local scene = app:switch("battle", { stage_id = stage_id, skip_tips = true })
	local hud, board = scene.hud, scene.board
	hud.show_glove, hud.fertilizer_btn, hud.hammer_btn, hud.gold_btn = true, true, true, true
	local boxes = hud:touch_boxes(scene.world)
	local hits, overlaps, worst = 0, 0, math.huge
	local rects = {}
	for _, entry in ipairs(boxes) do
		local x, y, w, h = hud:hit_box_of(entry.box)
		worst = math.min(worst, math.min(w, h) * app.canvas.scale)
		rects[#rects + 1] = { x = x, y = y, w = w, h = h, key = tostring(entry.key) }
		for row = 1, board.rows do
			for col = 1, board.cols do
				local cx, cy, cw, ch = board:cell_rect(col, row)
				if x < cx + cw - 0.5 and cx < x + w - 0.5 and y < cy + ch - 0.5 and cy < y + h - 0.5 then
					hits = hits + 1
					if hits <= 3 then
						print(("    压格：%s ↔ 第 %d 行第 %d 列"):format(tostring(entry.key), row, col))
					end
				end
			end
		end
	end
	for i = 1, #rects do
		for j = i + 1, #rects do
			local a, b = rects[i], rects[j]
			if a.x < b.x + b.w - 0.5 and b.x < a.x + a.w - 0.5
				and a.y < b.y + b.h - 0.5 and b.y < a.y + a.h - 0.5 then
				overlaps = overlaps + 1
				if overlaps <= 3 then
					print(("    重叠：%s ↔ %s"):format(a.key, b.key))
				end
			end
		end
	end
	check(("%s：stage %d（棋盘上沿 %d）横版 HUD 命中区不压格子"):format(tag, stage_id, board.y),
		hits == 0, hits .. " 处")
	check(("%s：stage %d 横版 HUD 命中区不重叠"):format(tag, stage_id), overlaps == 0, overlaps .. " 对")
	check(("%s：stage %d 全部工具命中区不小于 44 CSS px"):format(tag, stage_id), worst >= 44 - 0.01,
		("最窄 %.1f CSS px"):format(worst))
end
hud_vs_cells("横版 1280×720", 1280, 720, 1359)

-- 非 Button 的触达区：图鉴卡片与选关卡片按各自的命中函数实测。
local Almanac = require "src.scenes.almanac"
check("图鉴竖版卡片命中区不小于 44 CSS px",
	Almanac.portrait_card_at(nil, 48 + 383, 408 + 163) == 1
	and Almanac.portrait_card_at(nil, 48 + 384, 408) == nil
	and 164 * 0.4 >= 44)
local LevelSelect = require "src.scenes.level_select"
local cards = LevelSelect.visible { lists = { { { id = 1 } } }, tab = 1, portrait = true }
check("选关竖版卡片命中区不小于 44 CSS px",
	#cards == 1 and cards[1].w == 384 and cards[1].h * 0.4 >= 44,
	("w=%s h=%.1f"):format(tostring(cards[1] and cards[1].w), (cards[1] and cards[1].h or 0) * 0.4))

if failures > 0 then error("触达尺寸门禁失败：" .. failures) end
print("all touch target tests passed")
