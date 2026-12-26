-- 真实图集 + 捕获绘制命令。验证关节树和资源分包，不依赖窗口或材质扩展。
local atlas = require "gen.data.atlas"
local rigs = require "gen.rigs"
local god = require "src.modes.god"
local challenges = require "src.data.challenges"
local facing = require "src.view.facing"
facing.load()
local function check(key)
	assert(rigs[key] and atlas[key], key)
	local direction = rigs[key].kind == "plants" and "up" or "down"
	assert(atlas[facing.art(key, direction)], key)
end
for _, group in ipairs { "level", "customIZ" } do
	for _, level in ipairs(challenges.stages(group)) do
		assert(atlas["bg_" .. level.sceneKey], level.sceneKey)
		local detail = assert(require("src.data.catalog").stage_detail(level.id))
		for _, list in ipairs { "usePlant", "zombiesToAppear", "izZombies", "presentPlants", "izPlants", "prePlant" } do
			for _, key in ipairs(detail[list] or {}) do check(type(key) == "table" and key.id or key) end
		end
	end
end
for _, map in pairs(god.assets().mapScenes) do assert(atlas["bg_"..map], map) end
for _, route in ipairs(god.routes) do
	for _, id in ipairs(route) do check(god.unit_id(id)) end
end
for _, id in ipairs(god.assets().zombiesToAppear) do check(id) end
for _, kind in ipairs { "CherryFume", "GarlicCabbage", "ThreePot" } do
	local data = require("gen.rigs." .. kind)
	assert(data.parts[3].parent == 2 and atlas["p"..data.parts[3].sprite].bundle == rigs[kind].bundle)
end
local missing
package.loaded["src.view.sprites"] = {
	bundle = function() return true end,
	known = function(name) return atlas[name] ~= nil end,
	get = function(name) if name ~= missing and atlas[name] then return name end end,
	size = function(name) return atlas[name].w, atlas[name].h end,
}
local puppet = require "src.view.clay_rig"
local action = require "src.view.clay_actions"
local draws = {}
local batch = {
	layer = function(self, scale, angle, x, y) self.pose = { a = angle, x = x, y = y } end,
	add = function(self, id) draws[id] = self.pose end,
}
for _, front in ipairs { false, true } do
	local z = { kind = "NormalZombie", id = 3, state = "walk" }
	local a = { stride = .25 }
	local function step()
		draws = {}
		assert(puppet.zombie(batch, a, z, front, 0, 0, 100, nil, .25))
	end
	step()
	assert(a.pose[2].a * a.pose[3].a < 0)
	local before = draws.fx_joint_near.a
	action.step(a, z, .47)
	step()
	assert(before * draws.fx_joint_near.a < 0)
	z.state = "attack"
	action.step(a, z, .25)
	step()
	assert(a.walk_weight < .01)
	z.lose_hand = true
	step()
	assert(not draws.fx_joint_near and draws.fx_joint_far)
	for _, kind in ipairs { "ConeZombie", "BucketZombie", "DoorZombie", "PaperZombie", "FootballZombie", "FlagZombie" } do
		z.kind, z.lose_hand = kind, false
		step()
		assert(a.pose.n >= 8)
	end
	for _, kind in ipairs { "PeaShooter","DoubleShooter","SnowPea","SnowPeaShooter","GatlingPea",
		"TwinFlower","PeaSunflower","ThreePeater","SunFlower" } do
		local p = { kind = kind, id = 4 }
		assert(puppet.plant(batch, a, p, 1, front, 0, 0, 100))
		local head, leaf = a.pose[3], draws.fx_joint_left
		local x, y = head.x, head.y
		a.released = 1
		assert(puppet.plant(batch, a, p, 1.067, front, 0, 0, 100))
		assert(leaf.x == draws.fx_joint_left.x and leaf.y == draws.fx_joint_left.y)
		assert(math.abs(head.x-x)+math.abs(head.y-y) > 2)
		a.released = nil
	end
end
do
	local H = require "tests.lib.harness"
	local rules = require "src.battle.rules"
	local Actors = require "src.view.actors"
	local Projection = require "src.view.battle_projection"
	local direct = { pea = true, snow = true, split = true, multi = true, homing = true }
	-- 地雷从爆心散射。其余直射类都要有当前头部挂点或卡图标定，新增植物也要覆盖。
	for kind, def in pairs(rules.plants) do
		if not direct[def.projectile or def.bullet] or kind == "PeaMine" or kind == "ThreeMine" then
			goto continue
		end
		local w = H.world { scene = "Day" }
		local plant = w:place_preplant { id = kind, col = 2, row = 3 }
		local target = w:spawn_zombie("NormalZombie", 3)
		target.x = plant.x + w.board.cw * 1.2
		local view = Actors.new { cell_h = w.board.ch }
		local actor = assert(view:plant_actor(plant))
		view.clay = true
		w:fire_projectile(plant, def, kind == "ThreePeater" and "volley" or "pea_release", 1)
		assert(#w.projectiles > 0, kind)
		if kind == "ThreePeater" then assert(#w.projectiles == 3) end
		local portrait = Projection.new(w.board, { x = 0, y = 0, w = 800, h = 1200 })
		for _, projection in ipairs { false, portrait } do
			view:draw_plants(batch, w, nil, w.board.cw, projection)
			for _, shot in ipairs(w.projectiles) do
				assert(shot.launch_id == plant.id, kind)
				local x, y = shot.launch_x, shot.launch_y
				if projection then
					local ground = w.board:row_bottom(shot.row)
					x, y = projection:elevated(x, ground, ground - y)
				end
				local sx, sy = view:shot_position(w, shot, x, y, projection)
				local dx = (sx - actor.foot_x) * (shot.dir or 1) / actor.draw_height
				local dy = (actor.foot_y - sy) / actor.draw_height
				assert(dx > -.5 and dx < .5 and dy > 0 and dy < 1, kind)
				if actor.has_mouths then
					local mouth = actor.mouths[shot.row - plant.row]
					assert(math.abs(sx - mouth.x) < .001 and math.abs(sy - mouth.y) < .001, kind)
				else
					assert(puppet.muzzles[kind], kind)
				end
				if not projection then
					if kind == "PeaShooter" then
						assert(dx > .26 and dx < .42 and dy > .55 and dy < .72, "豌豆嘴口落在头部右沿")
					elseif kind == "LanternSplit" or kind == "UltimateLanternSplit" then
						assert(dx > .35, kind)
					end
				end
				w.time = shot.launch_time + .25
				local tx, ty = view:shot_position(w, shot, x, y, projection)
				assert(tx == x and ty == y, kind)
				w.time = shot.launch_time
			end
		end
		::continue::
	end
end
draws, missing = {}, "fx_joint_left"
assert(not puppet.plant(batch, {}, { kind="PeaShooter", id=5 }, 0, false, 0, 0, 100))
assert(not next(draws))
print("clay puppet and mode coverage OK")
