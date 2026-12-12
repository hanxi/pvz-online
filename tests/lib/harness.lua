-- 机制测试夹具：统一断言、关卡/世界构造、按秒推进与事件查询。
-- 只给新用例使用；旧用例保持各自原有断言，避免为了换写法动历史断言。
package.path = "./?.lua;" .. package.path

local Board = require "src.core.board"
local World = require "src.battle.world"
local Host = require "src.battle.host"
local Rules = require "src.battle.rules"

local H = {
	failures = 0,
	checks = 0,
}

function H.check(name, ok, detail)
	H.checks = H.checks + 1
	if ok then
		print(("  ok    %s"):format(name))
	else
		H.failures = H.failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
	return ok and true or false
end

function H.eq(name, got, want, detail)
	local ok = got == want
	if not ok then
		detail = detail and (detail .. " ") or ""
		detail = detail .. ("got=%s want=%s"):format(tostring(got), tostring(want))
	end
	return H.check(name, ok, detail)
end

function H.near(name, got, want, eps, detail)
	eps = eps or 1e-6
	local ok = type(got) == "number" and math.abs(got - want) <= eps
	if not ok then
		detail = detail and (detail .. " ") or ""
		detail = detail .. ("got=%s want=%s eps=%s"):format(tostring(got), tostring(want), tostring(eps))
	end
	return H.check(name, ok, detail)
end

function H.section(name)
	print(("\n[%s]"):format(name))
end

function H.finish(label)
	print(("\n%d checks, %d failed"):format(H.checks, H.failures))
	if H.failures > 0 then
		print(("FAILED: %d"):format(H.failures))
		os.exit(1)
	end
	print(label or "ALL OK")
end

-- 构造关卡表：scene 可以是 Board 实例或场景 key；cells 是格子特性（墓地/弹坑/冰道）。
function H.level(opts)
	opts = opts or {}
	local board = opts.board
	if not board then
		board = Board.of(opts.scene or "Pool")
	end
	return {
		id = opts.id or "harness-level",
		name = opts.name,
		board = board,
		sun = opts.sun or 100000,
		deck = opts.deck or {},
		pre = opts.pre,
		waves = opts.waves or { { at = 99999, list = {} } },
		mode = opts.mode or "level",
		seed = opts.seed or 20261212,
		izPlants = opts.izPlants,
		izZombies = opts.izZombies,
		redlineColumn = opts.redlineColumn,
		conveyor = opts.conveyor,
		hp_mult = opts.hp_mult,
		speed_adder = opts.speed_adder,
		features = opts.features,
		glove_cd = opts.glove_cd,
		auto_sun = opts.auto_sun,
	}
end

function H.world(opts)
	return World.new(H.level(opts))
end

-- 按秒推进；dt 默认 1/60，返回实际推进的帧数。
function H.tick(world, seconds, dt)
	dt = dt or 1 / 60
	local n = 0
	local steps = math.max(0, math.floor((seconds or 0) / dt + 1e-9))
	for _ = 1, steps do
		world:tick(dt)
		n = n + 1
		if world.state ~= "playing" then
			break
		end
	end
	return n
end

function H.tick_once(world, dt)
	world:tick(dt or 1 / 60)
	return world
end

function H.spawn(world, kind, row, col)
	if col then
		return world:place_zombie(kind, row, col)
	end
	return world:spawn_zombie(kind, row)
end

function H.plant(world, kind, col, row)
	local ok, why = world:plant(col, row, kind)
	if not ok then
		error(("plant %s@%d,%d failed: %s"):format(tostring(kind), col, row, tostring(why)), 2)
	end
	return world:plant_at(col, row)
end

function H.events(world, ev_type)
	local out = {}
	for _, ev in ipairs(world.events or {}) do
		if not ev_type or ev.type == ev_type then
			out[#out + 1] = ev
		end
	end
	return out
end

function H.has_event(world, ev_type)
	return #H.events(world, ev_type) > 0
end

function H.alive(world)
	return world:alive_zombies()
end

function H.find_zombie(world, kind)
	for _, z in ipairs(world.zombies) do
		if (not kind or z.kind == kind) and z.state ~= "die" then
			return z
		end
	end
	return nil
end

function H.find_plant(world, kind, col, row)
	if col and row then
		return world:plant_at(col, row)
	end
	for _, p in ipairs(world.plants) do
		if not kind or p.kind == kind then
			return p
		end
	end
	return nil
end

-- 把僵尸放到指定 x（用于验证范围/溅射边界），并返回它。
function H.set_zombie_x(zombie, x)
	zombie.x = x
	return zombie
end

function H.replay(level, cmds, ticks, dt)
	local log = {}
	for _, item in ipairs(cmds or {}) do
		log[#log + 1] = { tick = item.tick or 0, cmd = item.cmd or item }
	end
	return Host.replay(level, log, dt or 1 / 60, ticks)
end

function H.assert_no_nan(world, label)
	local ok = world.time == world.time and world.sun == world.sun
	if not ok then
		return H.check(label or "世界数值有限", false, "time/sun 出现 NaN")
	end
	for _, z in ipairs(world.zombies) do
		if z.x ~= z.x or z.hp ~= z.hp then
			return H.check(label or "僵尸数值有限", false, z.kind)
		end
	end
	for _, p in ipairs(world.plants) do
		if p.hp ~= p.hp then
			return H.check(label or "植物数值有限", false, p.kind)
		end
	end
	return H.check(label or "世界数值有限", true)
end

return H
