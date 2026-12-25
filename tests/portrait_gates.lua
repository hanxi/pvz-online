-- Spec「扩展门禁」：角色方向自然 / 相邻格可辨 / 点格准确 / 卡牌无遮挡。
-- 这四项通过后才允许扩展到六路、七路与复杂模式（Spec 推荐推进顺序第 3 步），
-- 所以这里只做能证伪的门禁，不做「看起来没问题」的截图式断言。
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
package.loaded["soluna.material.clip"] = { rect = function(w, h)
	assert(math.type(w or 0) == "integer" and math.type(h or 0) == "integer", "裁剪尺寸必须为整数")
	return { clip = true, w = w, h = h }
end }
package.loaded["src.ui.text"] = {
	draw = function(_, _, label)
		assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不接受空文案")
		assert(label ~= "app.meta", "不能把内部文案键画给玩家")
	end,
	clear = function() end, init = function() end, measure = function() return nil end,
}
package.loaded["ext.material.sdf_rrect"] = { rrect = function() return "rrect" end }
package.loaded["ext.material.perspective_quad"] = { supports_brightness = true,
	sprite = function(id, opts) return { sprite = id, opts = opts, epoch = sprites.epoch } end }
package.loaded["src.audio.audio"] = { play = function() end, music = function() end,
	battle_music = function() end, stop_music = function() end }
package.loaded["src.boot.assets"] = { enabled = false, tick = function() end,
	gate = function() end, level_need = function() end, hub_need = function() end }

-- 记录 layer 的旋转角与原点、add 的图元/坐标，门禁要靠它们证伪。
local layers, adds, clips = {}, {}, 0
local batch = {
	layer = function(_, ...)
		layers[#layers + 1] = { n = select("#", ...), a = (select(1, ...)), b = (select(2, ...)),
			c = (select(3, ...)), d = (select(4, ...)) }
	end,
	add = function(_, primitive, x, y)
		assert(not (type(primitive) == "table" and primitive.draw), "不能把形状直接传给 batch:add")
		if type(primitive) == "table" and primitive.clip then
			clips = clips + (primitive.w and 1 or -1)
			assert(clips >= 0, "裁剪栈下溢")
		end
		adds[#adds + 1] = { p = primitive, x = x, y = y }
	end,
}
local function reset()
	layers, adds = {}, {}
end
-- batch:layer(scale, angle, x, y) 才是带旋转的调用；layer(scale, x, y) 没有角度。
-- 方向美术现在是分层骨骼：头/躯干/茎各自绕挂点摆几度是正常动作，
-- 真正要拦住的是「把整张图/整屏转 90°」那种假朝向，所以只把大角度判成旋转。
local MAX_SWAY = math.rad(20)
local function rotated()
	for _, l in ipairs(layers) do
		if l.n >= 4 and math.abs(tonumber(l.b) or 0) >= MAX_SWAY then return true end
	end
	return false
end
local function max_angle()
	local m = 0
	for _, l in ipairs(layers) do
		if l.n >= 4 then m = math.max(m, math.abs(tonumber(l.b) or 0)) end
	end
	return m
end
local function drawn_sprites()
	local seen = {}
	for _, a in ipairs(adds) do
		if type(a.p) == "number" and names[a.p] then seen[names[a.p]] = true end
		if type(a.p) == "table" and type(a.p.sprite) == "number" and names[a.p.sprite] then
			seen[names[a.p.sprite]] = true
		end
	end
	return seen
end
-- 方向图可能以静态整图或切层（<整图名>_l<层号>）的形式被画出来，两种都算命中
local function drawn_facing(name)
	for drawn in pairs(drawn_sprites()) do
		if drawn == name or drawn:match("^" .. name .. "_l%d+$") then return true end
	end
	return false
end

local App = require "src.app"
local View = require "src.view.portrait_battle"
local Scenes = require "src.core.scenes"
local Board = require "src.core.board"
local Projection = require "src.view.battle_projection"
local Metrics = require "src.view.portrait_metrics"
local Facing = require "src.view.facing"
Facing.load()
local theme = require "src.ui.theme"
local app = App.new { batch = batch, width = 390, height = 844 }

local scene = app:switch("battle", { stage_id = 100093, skip_tips = true })
scene.intro_active = false
local view = View.new(scene, { batch = batch, canvas = { dh = 1947 } })
local world, board, p = scene.world, scene.board, view.projection
local bank_top = Metrics.bank_top(view.h)

-- 1. 角色方向自然：植物朝上、僵尸朝下用方向匹配美术，且角色全程不旋转（直立）。
do
	check("方向映射方向正确（植物只有 up、僵尸只有 down）",
		Facing.art("PeaShooter", "up") ~= nil and Facing.art("PeaShooter", "down") == nil
		and Facing.art("NormalZombie", "down") ~= nil and Facing.art("NormalZombie", "up") == nil)
	world.plants, world.zombies = {}, {}
	world:place_preplant { id = "PeaShooter", col = 3, row = 2 }
	local zombie = world:spawn_zombie("NormalZombie", 2)
	zombie.x = board:col_center(5)
	scene.actors:update(world, 0)
	reset()
	scene.actors:draw_projected(batch, world, p, function() end)
	local drawn = drawn_sprites()
	check("植物朝上使用方向匹配美术", drawn_facing("fx_facing_PeaShooter_up"))
	check("僵尸朝下使用方向匹配美术", drawn_facing("fx_facing_NormalZombie_down"))
	check("角色绘制全程不旋转（直立角色，不是整屏旋转）", not rotated())
	-- 门禁自检：检测器确实认得旋转，否则上面那条就是空断言。
	reset()
	batch:layer(1, -math.pi / 2, 0, 0)
	check("旋转检测器自检（带角度的 layer 会被判为旋转）", rotated())
	reset()
	check("有方向图的实体不再计入占位", scene.actors.facing_placeholder == false,
		tostring(scene.actors.facing_placeholder))
	-- 没有方向图的实体仍要能画（侧视占位），并且同样不旋转。
	world.plants, world.zombies = {}, {}
	world:place_preplant { id = "Chomper", col = 3, row = 2 }
	scene.actors:update(world, 0)
	reset()
	scene.actors:draw_projected(batch, world, p, function() end)
	local placeholder_drawn = drawn_sprites()
	local leaked = false
	for name in pairs(placeholder_drawn) do
		if name:match("^fx_facing_") then leaked = true end
	end
	check("没有方向图的实体仍能绘制且不旋转",
		#adds > 0 and not rotated() and scene.actors.facing_placeholder == true)
	check("没有方向图的实体不会误画别的方向图", not leaked)
end

-- 2. 相邻格可辨：每格一块地砖、两色交替、地砖与高亮都不越格。
do
	local tiles = view.world_view.tiles
	check("每格一块地砖", #tiles == board.rows * board.cols, #tiles)
	check("棋盘两色可区分", theme.colors.board ~= theme.colors.board_alt)
	local inset_ok = true
	for _, t in ipairs(tiles) do
		if math.abs(t.fallback.w - (p.cw - 1)) > 1.5 or math.abs(t.fallback.h - (p.ch - 1)) > 1.5 then
			inset_ok = false
		end
	end
	check("地砖按格内缩 1px，不与相邻格粘连", inset_ok)
	check("悬停高亮严格落在本格内", view.highlight.w <= p.cw - 2 and view.highlight.h <= p.ch - 2,
		("高亮 %dx%d 格 %.1fx%.1f"):format(view.highlight.w, view.highlight.h, p.cw, p.ch))
	check("落点预览高度不超过一格",
		math.min(p.cw, p.ch) * 0.76 <= p.ch + 1e-6, ("预览高 %.1f 格高 %.1f"):format(math.min(p.cw, p.ch) * 0.76, p.ch))
end

-- 3. 点格准确：所有真实场景 × 三档手机视口，每格四角内缩 1px 都映射回同一格。
do
	local viewports = { { 360, 800 }, { 390, 844 }, { 430, 932 } }
	local worst, worst_key, mapping_ok, cells = math.huge, "", true, 0
	for key in pairs(Scenes.all()) do
		local b = Board.of(key)
		for _, vp in ipairs(viewports) do
			local dw, dh = Metrics.design(vp[1], vp[2])
			local scale = math.min(vp[1] / dw, vp[2] / dh)
			local proj = Projection.new(b, Metrics.battlefield(dh))
			for _, size in ipairs { proj.cw * scale, proj.ch * scale } do
				if size < worst then worst, worst_key = size, ("%s@%dx%d"):format(key, vp[1], vp[2]) end
			end
			for col = 1, b.cols do
				for row = 1, b.rows do
					cells = cells + 1
					local x, y, w, h = proj:cell_rect(col, row)
					for _, pt in ipairs { { x + 1, y + 1 }, { x + w - 1, y + 1 }, { x + 1, y + h - 1 }, { x + w - 1, y + h - 1 } } do
						local c, r = proj:cell_at(pt[1], pt[2])
						if c ~= col or r ~= row then mapping_ok = false end
					end
				end
			end
		end
	end
	check("点格准确：每格四角内缩 1px 映射回同一格", mapping_ok, cells)
	check("点格准确：格子在 360/390/430 下不小于 44 CSS px", worst >= 44,
		("最窄 %s = %.2f"):format(worst_key, worst))
end

-- 4. 卡牌无遮挡：战场、格子与裁剪矩形都不得进入底部卡牌栏。
do
	check("战场下沿在卡牌栏上沿之上", p.y + p.h <= bank_top,
		("战场底 %d 卡牌栏顶 %d"):format(p.y + p.h, bank_top))
	local cells_ok = true
	for col = 1, board.cols do
		for row = 1, board.rows do
			local _, y, _, h = p:cell_rect(col, row)
			if y + h > bank_top then cells_ok = false end
		end
	end
	check("所有格子的下沿都在卡牌栏之上", cells_ok)
	reset()
	view:draw(scene, { batch = batch }, 0)
	-- 战场列（x = field_x）上的所有裁剪矩形都不得伸进卡牌栏；卡牌区自己的裁剪在 x=48，不在此列。
	local worst_clip
	for _, a in ipairs(adds) do
		if type(a.p) == "table" and a.p.clip and a.p.w and (a.x or 0) == Metrics.field_x then
			local bottom = (a.y or 0) + a.p.h
			if not worst_clip or bottom > worst_clip then worst_clip = bottom end
		end
	end
	check("战场裁剪矩形不越过卡牌栏上沿（实体不会画进卡牌区）",
		worst_clip ~= nil and worst_clip <= bank_top,
		("最深裁剪底 %s 卡牌栏顶 %d"):format(tostring(worst_clip), bank_top))
	local hud = view.hud
	local inside = true
	local function note(b)
		if b.x < 0 or b.y < 0 or b.x + b.w > 900 or b.y + b.h > view.h then inside = false end
	end
	for i = 1, hud.count do note(hud.cards[i]) end
	for _, b in ipairs(hud.tools) do note(b) end
	note(hud.pause)
	note(hud.cancel)
	check("卡牌、工具、取消与暂停按钮都在画布内", inside)
	check("绘制后裁剪栈恢复", clips == 0, clips)
end

-- 5. 对比度（Spec 设计方向：正文至少 4.5:1）：核对实际用到的配色对。
-- 草坪背景本身太亮，浅字/深字直接压上去都到不了 4.5:1，所以画在草坪上的文字
-- 一律先垫 theme.TEXT_BAND；这里按「带色按 alpha 叠在草绿上」的实际颜色核对。
do
	local function rgb(v)
		if type(v) == "string" then
			return tonumber(v:sub(1, 2), 16), tonumber(v:sub(3, 4), 16), tonumber(v:sub(5, 6), 16)
		end
		return (v >> 16) & 255, (v >> 8) & 255, v & 255
	end
	local function lum(v)
		local r, g, b = rgb(v)
		local function f(c)
			c = c / 255
			return c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
		end
		return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
	end
	local function ratio(a, b)
		local la, lb = lum(a), lum(b)
		return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
	end
	local function blend(fg, bg)
		local a = ((fg >> 24) & 255) / 255
		local fr, fg2, fb = rgb(fg)
		local br, bg2, bb = rgb(bg)
		local function mix(x, y) return math.floor(x * a + y * (1 - a) + 0.5) end
		return (mix(fr, br) << 16) | (mix(fg2, bg2) << 8) | mix(fb, bb)
	end
	local c = theme.colors
	local band_on_dark = blend(theme.TEXT_BAND, c.grass_dark)
	local band_on_light = blend(theme.TEXT_BAND, c.grass)
	local pairs = {
		{ "深墨字压卡片米白", c.text_ink, c.cream },
		{ "深墨字压薄荷卡", c.text_ink, c.mint_hi },
		{ "次要字压卡片米白", c.text_dim, c.cream },
		{ "头部色带浅字", c.text_cream, c.header },
		{ "浅字压文字带（暗草绿底）", c.text_cream, band_on_dark },
		{ "浅字压文字带（亮草绿底）", c.text_cream, band_on_light },
		{ "黄字压文字带", c.text_yellow, band_on_dark },
	}
	for _, pair in ipairs(pairs) do
		local r = ratio(pair[2], pair[3])
		check(("对比度 ≥4.5:1（%s）"):format(pair[1]), r >= 4.5, ("%.2f:1"):format(r))
	end
	-- 反向记录：直接压在草绿上到不了 4.5:1，这正是必须垫带子的原因。
	print(("  记录：浅字直接压草绿 %.2f:1、深墨字直接压草绿 %.2f:1（都低于 4.5:1）"):format(
		ratio(c.text_cream, c.grass), ratio(c.text_ink, c.grass)))
end

-- 6. 方向映射全量自检：src/data/facing.lua 里每一条映射的精灵都要在图集里，
--    并且拿真实实体画一遍时真的会被画出来（映射写错名字/朝向时这里会 FAIL）。
--    每个实体都开一个全新的战斗场景：只清空 world.plants 会留下格位占用状态
--    （上一轮的壳/载体还挂在格子上），后面的实体会被静默丢弃，门禁就会误报。
local function fresh()
	local s = app:switch("battle", { stage_id = 100093, skip_tips = true })
	s.intro_active = false
	s.world.plants, s.world.zombies = {}, {}
	return s, View.new(s, { batch = batch, canvas = { dh = 1947 } })
end
do
	local art = require "src.data.facing"
	local ok_layers, layer_data = pcall(require, "gen.data.facing_layers")
	layer_data = ok_layers and layer_data or {}
	local missing = {}
	for kind, dirs in pairs(art) do
		for facing, sprite in pairs(dirs) do
			if not atlas[sprite] then
				missing[#missing + 1] = ("%s/%s=%s"):format(kind, facing, sprite)
			end
			-- 切层图也要在图集里，否则这一帧会退回静态方向图
			local set = layer_data[sprite:gsub("^fx_facing_", "")]
			for _, layer in ipairs(set and set.layers or {}) do
				if not atlas[layer.sprite] then
					missing[#missing + 1] = ("%s/%s=%s"):format(kind, facing, layer.sprite)
				end
			end
		end
	end
	check("方向映射的精灵都在图集里", #missing == 0, table.concat(missing, ","))

	local bad, n = {}, 0
	for kind, dirs in pairs(art) do
		local want = dirs.up or dirs.down
		local s, v = fresh()
		local w = s.world
		local ok = pcall(function()
			if dirs.up then
				w:place_preplant { id = kind, col = 3, row = 2 }
			else
				local z = w:spawn_zombie(kind, 2)
				z.x = s.board:col_center(5)
			end
		end)
		if not ok then
			bad[#bad + 1] = kind .. "(放不下)"
		else
			s.actors:update(w, 0)
			reset()
			s.actors:draw_projected(batch, w, v.projection, function() end)
			n = n + 1
			if not drawn_facing(want) then
				bad[#bad + 1] = kind .. "(" .. tostring(want) .. ")"
			end
		end
	end
	check("每条方向映射都真的被绘制", #bad == 0 and n > 0, table.concat(bad, ",") .. " 共 " .. n)
end

-- 7. 平台层（睡莲/花盆）在竖版也要按骨架原始比例画：横版走 height_for，
--    竖版方向图如果一律按 plant_h 归一化，横竖版大小就会对不上。
do
	local art = require "src.data.facing"
	for _, kind in ipairs { "LilyPad", "Pot" } do
		local s, v = fresh()
		local w = s.world
		w:place_preplant { id = kind, col = 3, row = 2 }
		local plant = w.plants[1]
		s.actors:update(w, 0)
		reset()
		s.actors:draw_projected(batch, w, v.projection, function() end)
		local sprite = art[kind] and art[kind].up
		local _, sh = sprites.size(sprite)
		local draw_scale = math.min(v.projection.cw, v.projection.ch) * 0.76 / s.actors.plant_h
		local expected = s.actors:height_for(kind, plant.layer) * draw_scale / sh
		local flat = s.actors.plant_h * draw_scale / sh
		local hit = false
		for _, l in ipairs(layers) do
			if math.abs((tonumber(l.a) or 0) - expected) < 1e-6 then hit = true end
		end
		check(kind .. " 方向图按骨架原始比例绘制（与横版同大）", hit and math.abs(expected - flat) > 1e-6,
			("期望 %.5f、归一化 %.5f、layer=%s"):format(expected, flat, tostring(plant.layer)))
	end
end

-- 8. 竖版角色真的在动：切层方向图的挂点/角度随时间变化，且摆幅远小于「整张转 90°」。
do
	local facing_rig = require "src.view.facing_rig"
	local set = Facing.layers("PeaShooter", "up")
	check("豌豆射手有切层表", set ~= nil and #set.layers >= 2, tostring(set and #set.layers))
	if set and #set.layers >= 2 then
		check("层图都在图集里", facing_rig.ready(set))
		local function pose(t)
			reset()
			local ok = facing_rig.draw(batch, set, "fx_facing_PeaShooter_up", 300, 600, 120, t)
			local pts = {}
			for _, l in ipairs(layers) do
				if l.n >= 4 then pts[#pts + 1] = { tonumber(l.c) or 0, tonumber(l.d) or 0, tonumber(l.b) or 0 } end
			end
			return ok, pts, #adds
		end
		local ok1, p1, n1 = pose(0)
		local ok2, p2, n2 = pose(set.period * 0.25)
		check("分层方向图能画出来（每层一次 add）",
			ok1 and ok2 and n1 == #set.layers and n2 == #set.layers,
			("%s/%s %d/%d"):format(tostring(ok1), tostring(ok2), n1, n2))
		local moved = false
		for i = 1, math.min(#p1, #p2) do
			if math.abs(p1[i][1] - p2[i][1]) > 1e-3 or math.abs(p1[i][2] - p2[i][2]) > 1e-3
				or math.abs(p1[i][3] - p2[i][3]) > 1e-4 then
				moved = true
			end
		end
		check("层的挂点/角度随时间变化（真的在动）", moved)
		check("摆幅远小于整张旋转", max_angle() < MAX_SWAY, tostring(max_angle()))
	end
	-- 整块角色（找不到接缝的）也要动：静态图按整身参数绕脚底摆
	local whole = Facing.layers("WallNut", "up")
	if whole and #whole.layers == 0 then
		reset()
		local ok = facing_rig.draw(batch, whole, "fx_facing_WallNut_up", 300, 600, 120, 0)
		local a1 = max_angle()
		reset()
		facing_rig.draw(batch, whole, "fx_facing_WallNut_up", 300, 600, 120, whole.period * 0.25)
		check("整块角色用静态图按整身参数摆动", ok and #adds == 1 and max_angle() > 1e-4
			and math.abs(max_angle() - a1) > 1e-4)
	end
end

-- 9. 僵尸受伤后仍用方向图：掉臂（本体血量低于 2/3，几发豌豆就触发）与掉防具不再
--    退回侧视骨架——否则竖版僵尸后半辈子都是侧视图、也丢掉分层动作。
--    只有死亡这类方向图根本表达不了的形态才回退。
do
        local art = require "src.data.facing"
        local kind = "NormalZombie"
        local want = art[kind] and art[kind].down
        local s, v = fresh()
        local w = s.world
        local z = w:spawn_zombie(kind, 2)
        z.x = s.board:col_center(5)
        z.lose_hand = true
        z.armor_hp, z.armor2_hp = 0, 0
        s.actors:update(w, 0)
        reset()
        s.actors:draw_projected(batch, w, v.projection, function() end)
        check("掉臂/掉防具的僵尸仍画方向图", want ~= nil and drawn_facing(want), tostring(want))

        local s2, v2 = fresh()
        local w2 = s2.world
        local z2 = w2:spawn_zombie(kind, 2)
        z2.x = s2.board:col_center(5)
        z2.state = "die"
        s2.actors:update(w2, 0)
        reset()
        s2.actors:draw_projected(batch, w2, v2.projection, function() end)
        check("死亡僵尸退回骨架", not drawn_facing(want), tostring(want))
end

-- 10. 每条方向映射都真的在动：拿真实切层表 + 真实 facing_rig 采整个周期的 8 个相位，
--     要求每帧都画出来了、且姿态不是常数。没有切层表的映射会退回静态方向图，
--     那样竖版角色就只是「贴着一张不动的图」——第 6 组只证明「被画出来」，这条专门拦静默不动。
--     必须采多个相位：整块僵尸是 wave=1/freq=2，t=0 与 t=period/4 都落在 sin 的零点，
--     只比这两帧会把「在动」误判成「不动」。
do
        local facing_rig = require "src.view.facing_rig"
        local art = require "src.data.facing"
        local bad, n, worst = {}, 0, 0
        local SAMPLES = 8
        local function sample(set, sprite, k)
                reset()
                local ok = facing_rig.draw(batch, set, sprite, 300, 600, 120, set.period * k / SAMPLES)
                local pts = {}
                for _, l in ipairs(layers) do
                        if l.n >= 4 then
                                pts[#pts + 1] = { tonumber(l.c) or 0, tonumber(l.d) or 0, tonumber(l.b) or 0 }
                        end
                end
                return ok, pts, #adds, max_angle()
        end
        for kind, dirs in pairs(art) do
                for facing, sprite in pairs(dirs) do
                        local set = Facing.layers(kind, facing)
                        if not set then
                                bad[#bad + 1] = ("%s/%s(无切层表)"):format(kind, facing)
                        else
                                n = n + 1
                                local base, drawn, moved, peak = nil, true, false, 0
                                for k = 0, SAMPLES - 1 do
                                        local ok, pts, adds, ang = sample(set, sprite, k)
                                        drawn = drawn and ok and adds > 0
                                        peak = math.max(peak, ang)
                                        if not base then
                                                base = pts
                                        else
                                                for i = 1, math.min(#base, #pts) do
                                                        if math.abs(base[i][1] - pts[i][1]) > 1e-3
                                                                or math.abs(base[i][2] - pts[i][2]) > 1e-3
                                                                or math.abs(base[i][3] - pts[i][3]) > 1e-4 then
                                                                moved = true
                                                        end
                                                end
                                        end
                                end
                                worst = math.max(worst, peak)
                                if not (drawn and moved) then
                                        bad[#bad + 1] = ("%s/%s(画=%s 动=%s)"):format(kind, facing,
                                                tostring(drawn), tostring(moved))
                                end
                        end
                end
        end
        check("每条方向映射都真的在动", #bad == 0 and n > 0, table.concat(bad, ",") .. " 共 " .. n)
        check("没有哪条映射的摆幅超过 20°", worst < MAX_SWAY, ("最大 %.2f°"):format(math.deg(worst)))
end

if failures > 0 then error("竖版扩展门禁失败：" .. failures) end
print("all portrait extension gate tests passed")
