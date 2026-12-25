-- 竖版呈现组件覆盖所有真实关卡与场景；这是组件验收，不替代浏览器或完整交互门禁。
package.path = "./?.lua;" .. package.path
local failures = 0
local function check(name, ok, detail)
	if ok then print("  ok    " .. name) else failures = failures + 1; print("  FAIL  " .. name .. " " .. tostring(detail or "")) end
end
local Save = require "src.save"
Save.data = { settings = { display_mode = "portrait" } }
Save.save = function() return true end
Save.clear_progress()
local atlas = require "gen.data.atlas"
local names, ids, next_id = {}, {}, 0
local function sprite_id(name)
	if not ids[name] then next_id = next_id + 1; ids[name] = next_id; names[next_id] = name end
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
package.loaded["src.ui.text"] = { draw = function(_, _, label)
	assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不接受空文案")
end, clear = function() end, init = function() end, measure = function() return nil end }
package.loaded["ext.material.sdf_rrect"] = { rrect = function() return "rrect" end }
local streams = 0
package.loaded["ext.material.perspective_quad"] = { supports_brightness = true,
	sprite = function(id, opts) streams = streams + 1; return { sprite = id, opts = opts, epoch = sprites.epoch } end }
package.loaded["src.audio.audio"] = { play = function() end, music = function() end,
	battle_music = function() end, stop_music = function() end }
package.loaded["src.boot.assets"] = { enabled = false, tick = function() end,
	gate = function() end, level_need = function() end, hub_need = function() end }
local clips, commands = 0, 0
local batch = { layer = function() end, add = function(_, primitive)
	assert(not (type(primitive) == "table" and primitive.draw), "不能把形状直接传给 batch:add")
	if type(primitive) == "table" and primitive.clip then
		clips = clips + (primitive.w and 1 or -1)
		assert(clips >= 0, "裁剪栈下溢")
	end
	commands = commands + 1
end }
local App = require "src.app"
local View = require "src.view.portrait_battle"
local Catalog = require "src.data.catalog"
local Scenes = require "src.core.scenes"
local World = require "src.battle.world"
local Hud = require "src.ui.hud"
local Projection = require "src.view.battle_projection"
local Metrics = require "src.view.portrait_metrics"
local WorldView = require "src.view.portrait_world"
local app = App.new { batch = batch, width = 390, height = 844 }
local modes, scene_keys, tested = {}, {}, 0
-- 触达口径：记录所有关卡竖版 HUD 按钮的最小设计尺寸，稍后按最窄视口换算成 CSS px。
local min_button = math.huge
local function note_button(b)
	if b then min_button = math.min(min_button, b.w, b.h) end
end
for _, stage in ipairs(Catalog.stages()) do
	local ok, err = pcall(function()
		local scene = app:switch("battle", { stage_id = stage.id, skip_tips = true })
		scene.intro_active = false
		local view = View.new(scene, { batch = batch, canvas = { dh = 1947 } })
		local before = scene.world:hash()
		scene.actors:update(scene.world, 0)
		view:draw(scene, { batch = batch }, 0)
		assert(scene.world:hash() == before, "绘制改变了 World")
		assert(clips == 0, "绘制后裁剪栈未恢复")
		assert(#view.world_view.tiles == scene.board.rows * scene.board.cols, "遗漏种植格")
		assert(view.hud.count == #scene.hud:card_list(scene.world), "遗漏真实卡槽")
		for i = 1, view.hud.count do note_button(view.hud.cards[i]) end
		for _, b in ipairs(view.hud.tools) do note_button(b) end
		note_button(view.hud.pause)
		note_button(view.hud.cancel)
		modes[scene.world.iz and "iz" or scene.world.conveyor and "conveyor" or "normal"] = true
		scene_keys[scene.level.sceneKey] = true
		tested = tested + 1
	end)
	if not ok then check("关卡竖版呈现 " .. stage.id, false, err) end
end
check("所有 297 个真实关卡呈现组件可绘制", tested == 297, tested)
check("普通、传送带、IZ 均覆盖", modes.normal and modes.conveyor and modes.iz)
local H = require "tests.lib.harness"
local backgrounds_ok, scene_count = true, 0
for key in pairs(Scenes.all()) do
	local scene = app:switch("battle", { portrait_demo = true })
	scene.level = H.level { scene = key }
	scene.world = World.new(scene.level)
	scene.board = scene.level.board
	scene.scene = Scenes.get(key)
	scene.bg_name = "bg_" .. key
	scene.hud = Hud.new(scene.level)
	local p = Projection.new(scene.board, Metrics.battlefield(1947))
	local rendered = WorldView.new(scene, p)
	local before = scene.world:hash()
	rendered:ground(batch)
	rendered:fog_overlay(batch)
	assert(scene.world:hash() == before)
	assert(clips == 0)
	local m = rendered.bg_metrics
	local a = scene.board.art or scene:visual_assets().anchors[scene.scene.geometry] or scene:visual_assets().anchors.day
	local sx = a.cw and scene.board.cw / a.cw or scene:visual_assets().art_scale
	local sy = a.ch and scene.board.ch / a.ch or sx
	if scene.scene.geometry == "pool" and not a.ch then
		local _, ih = sprites.size(scene.bg_name)
		if ih > a.y then sy = scene.board.rows * scene.board.ch / (ih - a.y) end
	end
	local expected_x, expected_y = sx * p.ch / scene.board.cw, sy * p.cw / scene.board.ch
	local aligned = m ~= nil and math.abs(m.x * m.outer - expected_x) < 1e-8
		and math.abs(m.y * m.outer / expected_y - 1) * p.w < 0.5
	if not aligned then print("  background mismatch " .. key .. " " .. tostring(m and math.abs(m.y * m.outer / expected_y - 1) * p.w or "missing")) end
	backgrounds_ok = backgrounds_ok and aligned
	scene_count = scene_count + 1
end
check("覆盖全部场景背景与水格", scene_count == Scenes.count(), scene_count)
check("背景整数比缩放不累积半像素以上错位", backgrounds_ok)
do
	local scene = app:switch("battle", { portrait_demo = true })
	local p = Projection.new(scene.board, Metrics.battlefield(1947))
	local rendered = WorldView.new(scene, p)
	local world = scene.world
	local x, y = scene.board:col_center(3), scene.board:row_bottom(2)
	world.projectiles = {}
	local projectile_count = 0
	for kind in pairs(scene:visual_assets().projectiles) do
		projectile_count = projectile_count + 1
		world.projectiles[#world.projectiles + 1] = { kind = kind, row = 2, x = x, y = y - 50, angle = 0 }
	end
	world.projectiles[#world.projectiles + 1] = { kind = "trident", row = 2, x = x, y = y - 50, angle = math.pi }
	world.projectiles[#world.projectiles + 1] = { kind = "cherry", row = 2, x = x, y = y - 50 }
	world.kirov_bombs = { { x = x, y = scene.board:physics_y(x, y) - 60, row = 2, time = 0.3 } }
	world.rolling_balls = { { kind = "ice", x = x, y = y, life = 2 } }
	local elevated, projected_count = p.elevated, 0
	p.elevated = function(self, ...)
		projected_count = projected_count + 1
		return elevated(self, ...)
	end
	local ok, err = pcall(rendered.projectiles, rendered, batch)
	-- 以真实映射和实际投影调用为准，不把未经核实的弹种数量硬编码为门禁。
	check("所有正式弹种及滚动球、三叉戟、飞艇炸弹可绘制",
		ok and projected_count == #world.projectiles + #world.kirov_bombs + #world.rolling_balls,
		err or ("%d kinds, %d projected"):format(projectile_count, projected_count))
	for kind in pairs(scene:visual_assets().effects) do scene:spawn_fx(kind, x, y - 30, 1, 1, 2) end
	scene:spawn_hit_burst("snow", x, y - 30, 2)
	scene:spawn_dirt(x, y)
	ok, err = pcall(rendered.effects, rendered, batch)
	check("全部正式命中、枪口与爆炸效果可绘制", ok and #scene.fx > 10 and #scene.dirt > 0, err)
	world:set_feature(1, 1, "grave")
	world:set_feature(2, 1, "crater", 20)
	world:set_feature(4, 2, "ice", 20)
	world:set_feature(5, 2, "ice", 20)
	rendered:ground(batch)
	check("墓碑、弹坑与连续冰道恢复裁剪", clips == 0)
	local before_streams = streams
	sprites.epoch = sprites.epoch + 1
	rendered:background(batch)
	check("图集代数变化重建竖版背景材质", streams > before_streams and clips == 0)
	local sun = world:spawn_sun(x, y - 80, y, 25)
	sun.vy = -1
	local sx, sy = rendered:sun_position(sun)
	sun.y = sun.y - 40
	local nx, ny = rendered:sun_position(sun)
	check("阳光抛物高度不横穿路线", math.abs(nx - sx) < 1e-6 and ny < sy)
	rendered:suns(batch)
	world.suns = {}
	rendered:suns(batch)
	check("已消失阳光的呈现记录被回收", rendered.resources[sun.id] == nil)
	check("NightRoof 美术别名不改变逻辑场景", Scenes.art_key("NightRoof") == "Travel_roof_night"
		and require("src.core.board").of("NightRoof").key == "NightRoof")
end
-- 触达与点格门禁：Spec 要求的三档手机视口下，竖版格子与 HUD 按钮都得不小于 44 CSS px，
-- 且每格四角内缩 1px 必须映射回同一格（七路格子最窄，不能拿按钮尺寸达标代替格子误触验证）。
do
	local Board = require "src.core.board"
	local viewports = { { 360, 800 }, { 390, 844 }, { 430, 932 } }
	local worst, worst_key, mapping_ok, cells = math.huge, "", true, 0
	local worst_button, worst_button_scale = math.huge, 1
	for key in pairs(Scenes.all()) do
		local board = Board.of(key)
		for _, vp in ipairs(viewports) do
			local dw, dh = Metrics.design(vp[1], vp[2])
			local scale = math.min(vp[1] / dw, vp[2] / dh)
			local p = Projection.new(board, Metrics.battlefield(dh))
			for _, size in ipairs { p.cw * scale, p.ch * scale } do
				if size < worst then worst, worst_key = size, ("%s@%dx%d"):format(key, vp[1], vp[2]) end
			end
			if min_button * scale < worst_button then worst_button, worst_button_scale = min_button * scale, scale end
			for col = 1, board.cols do
				for row = 1, board.rows do
					cells = cells + 1
					local x, y, w, h = p:cell_rect(col, row)
					for _, pt in ipairs { { x + 1, y + 1 }, { x + w - 1, y + 1 }, { x + 1, y + h - 1 }, { x + w - 1, y + h - 1 } } do
						local c, r = p:cell_at(pt[1], pt[2])
						if c ~= col or r ~= row then mapping_ok = false end
					end
				end
			end
		end
	end
	check("竖版格子在 360/390/430 三档下不小于 44 CSS px", worst >= 44,
		("最窄 %s = %.2f"):format(worst_key, worst))
	check("竖版 HUD 按钮在 360/390/430 三档下不小于 44 CSS px", worst_button >= 44,
		("最小 %.2f（scale %.4f）"):format(worst_button, worst_button_scale))
	check("每格四角内缩 1px 都映射回同一格", mapping_ok, cells)
end
check("所有组件绘制恢复裁剪栈", clips == 0)
check("产生实际绘制与外部材质命令", commands > 1000 and streams > 0)
if failures > 0 then error("竖版呈现组件失败：" .. failures) end
print("all portrait world component tests passed")
