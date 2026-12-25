-- 横竖版同输入一致性：同样的逻辑命令（选卡、点格、收阳光、铲除、推进帧）在两种呈现下
-- 必须得到同一个 World 结果；同时覆盖竖版工具按钮走原输入路径。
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
local TMP_SAVE = "tmp/agent-portrait-parity-save.json"
os.remove(TMP_SAVE)
Save.PATH = TMP_SAVE
Save.reset()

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
package.loaded["src.ui.text"] = {
	draw = function(_, _, label)
		assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不能渲染空文案")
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

local batch = { layer = function() end, add = function(_, primitive)
	assert(not (type(primitive) == "table" and primitive.draw), "不能把自绘形状交给 batch:add")
end }

local App = require "src.app"
local Catalog = require "src.data.catalog"

local function make(mode, params)
	Save.set("display_mode", mode)
	local app = App.new { batch = batch,
		width = mode == "portrait" and 390 or 1280, height = mode == "portrait" and 844 or 720 }
	local scene = app:switch("battle", params)
	scene.intro_active = false
	return app, scene
end

local function cell_center(scene, col, row)
	local x, y, w, h
	if scene.portrait_view then
		x, y, w, h = scene.portrait_view.projection:cell_rect(col, row)
	else
		x, y, w, h = scene.board:screen_cell_rect(col, row)
	end
	return x + w / 2, y + h / 2
end

local function tap(app, scene, x, y)
	scene:mouse_move(app, x, y)
	scene:mouse_button(app, 0, 1, x, y)
	scene:mouse_button(app, 0, 0, x, y)
end

local function tap_cell(app, scene, col, row)
	local x, y = cell_center(scene, col, row)
	tap(app, scene, x, y)
end

local function tick(app, scene, frames)
	for _ = 1, frames do scene:frame(app, 1 / 60) end
end

local function tool_button(scene, key)
	if scene.portrait_view then
		for _, b in ipairs(scene.portrait_view.hud.tools) do
			if b.entry and b.entry.key == key then return b end
		end
		return nil
	end
	for _, entry in ipairs(scene.hud:tool_list(scene.world, true)) do
		if entry.key == key then
			return { x = entry.box.x, y = entry.box.y, w = entry.box.w, h = entry.box.h }
		end
	end
	return nil
end

local function tap_tool(app, scene, key)
	local b = tool_button(scene, key)
	if not b then return false end
	tap(app, scene, b.x + b.w / 2, b.y + b.h / 2)
	return true
end

-- 同一套逻辑命令在两种呈现下各跑一遍，返回关键状态。
local function run_sequence(mode, params, label)
	local app, scene = make(mode, params)
	local world = scene.world
	local list = scene.hud:card_list(world)
	check(label .. " 有可用卡牌 " .. mode, #list >= 2, #list)
	local first, second = list[1], list[2]

	scene:select_card(first.slot, first.kind)
	tap_cell(app, scene, 2, 2)
	scene:select_card(second.slot, second.kind)
	tap_cell(app, scene, 3, 2)
	tick(app, scene, 240)

	local sun = world:spawn_sun(scene.board:col_center(5), scene.board:row_bottom(3) - 60,
		scene.board:row_bottom(3) - 60, 25)
	if scene.portrait_view then
		local sx, sy = scene.portrait_view:sun_position(sun)
		tap(app, scene, sx, sy)
	else
		tap(app, scene, sun.x, sun.y)
	end
	tick(app, scene, 1)
	tick(app, scene, 600)

	-- 末行末列：六路/七路关卡最远的一格，两种呈现必须把它解析成同一个逻辑格。
	-- 记录 can_plant 收到的格子，而不是只看哈希——哈希一致无法证明点对了格子。
	local probed = {}
	local can_plant = world.can_plant
	world.can_plant = function(self, col, row, ...)
		probed[#probed + 1] = { col = col, row = row }
		return can_plant(self, col, row, ...)
	end
	world.sun = 99999
	world.cooldowns = {}
	scene:select_card(first.slot, first.kind)
	tap_cell(app, scene, scene.board.cols, scene.board.rows)
	tick(app, scene, 2)
	world.can_plant = can_plant
	local last = probed[#probed] or {}

	local shovel_used = tap_tool(app, scene, "shovel")
	tap_cell(app, scene, 2, 2)
	tick(app, scene, 2)

	return {
		hash = world:hash(),
		sun = world.sun,
		plants = #world.plants,
		zombies = #world.zombies,
		time = world.time,
		shovel = shovel_used,
		portrait = scene.portrait_view ~= nil,
		tool_state = scene.tool,
		cols = scene.board.cols,
		rows = scene.board.rows,
		last_col = last.col,
		last_row = last.row,
	}
end

local function compare(label, a, b)
	check(label .. " 横竖版世界哈希一致", a.hash == b.hash,
		("landscape=%s portrait=%s"):format(tostring(a.hash), tostring(b.hash)))
	check(label .. " 阳光一致", a.sun == b.sun, ("%s vs %s"):format(a.sun, b.sun))
	check(label .. " 植物数一致", a.plants == b.plants, ("%s vs %s"):format(a.plants, b.plants))
	check(label .. " 僵尸数一致", a.zombies == b.zombies, ("%s vs %s"):format(a.zombies, b.zombies))
	check(label .. " 推进时间一致", math.abs(a.time - b.time) < 1e-6, ("%s vs %s"):format(a.time, b.time))
	check(label .. " 两种呈现真的不同", a.portrait == false and b.portrait == true)
	check(label .. " 末行末列解析为同一逻辑格",
		a.last_col == a.cols and a.last_row == a.rows and b.last_col == b.cols and b.last_row == b.rows,
		("landscape=%s/%s portrait=%s/%s 期望=%s/%s"):format(tostring(a.last_col), tostring(a.last_row),
			tostring(b.last_col), tostring(b.last_row), tostring(a.cols), tostring(a.rows)))
	check(label .. " 铲子走原输入路径", a.shovel and b.shovel and a.tool_state == b.tool_state,
		tostring(a.tool_state) .. "/" .. tostring(b.tool_state))
end

-- 试玩关：只有两株植物和普通僵尸，最适合逐帧核对。
do
	local params = { portrait_demo = true }
	compare("试玩草坪", run_sequence("landscape", params, "试玩关"), run_sequence("portrait", params, "试玩关"))
end

-- 真实关卡：五路、六路、七路各取一关（Spec 要求覆盖三种路数）。
do
	local picked, skipped = {}, 0
	for _, stage in ipairs(Catalog.stages()) do
		local ok, _, probe = pcall(make, "landscape", { stage_id = stage.id, skip_tips = true })
		if not ok or not probe or not probe.world then
			skipped = skipped + 1
			if skipped == 1 then
				print(("  首个不可用关卡 %s：%s pending=%s gate=%s entering=%s"):format(
					tostring(stage.id), tostring(probe), tostring(probe and probe.pending),
					tostring(probe and probe.gate), tostring(probe and probe.entering)))
			end
		elseif not probe.world.iz and not probe.world.conveyor and not picked[probe.board.rows] then
			picked[probe.board.rows] = stage.id
		end
		if picked[5] and picked[6] and picked[7] then break end
	end
	for _, rows in ipairs { 5, 6, 7 } do
		local stage_id = picked[rows]
		check(("找到 %d 路真实关卡"):format(rows), stage_id ~= nil, "skipped=" .. skipped)
		if stage_id then
			local params = { stage_id = stage_id, skip_tips = true, seed = 20261224 }
			local label = ("%d 路真实关卡 %s"):format(rows, tostring(stage_id))
			compare(label, run_sequence("landscape", params, label), run_sequence("portrait", params, label))
		end
	end
end

os.remove(TMP_SAVE)
if failures > 0 then error("横竖版一致性回归失败：" .. failures) end
print("all portrait parity tests passed")
