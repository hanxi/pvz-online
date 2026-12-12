-- 联机页与战斗接入：用假 Match 对象验证状态机、Host 绑定、开局/断线收尾。
-- 不发网络；真实房间服的协议与双端哈希一致仍由 make test-match 覆盖。
package.path = "./?.lua;" .. package.path

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local draws = 0
local fake_batch = {}
fake_batch.add = function(_, prim)
	if type(prim) == "table" and prim.draw then
		error("batch:add 收到自绘形状（应调 :draw）")
	end
	draws = draws + 1
end
fake_batch.layer = function() draws = draws + 1 end
fake_batch.finish_ = function() end

package.loaded["soluna"] = {
	set_window_title = function() end,
	set_mouse_cursor = function() end,
	load_sprites = function() return {} end,
}
package.loaded["soluna.material.quad"] = {
	quad = function(w, h, c) return { w = w, h = h, c = c } end,
}
package.loaded["soluna.material.text"] = {
	styles = function() return {} end,
	block = function() return function() return { label = true } end end,
}
package.loaded["soluna.app"] = { quit = function() end }
package.loaded["src.audio.audio"] = {
	init = function() end,
	play = function() end,
	music = function() end,
	stop_music = function() end,
	battle_music = function() end,
	set_volume = function() end,
	get_volume = function() return 0.6 end,
	set_muted = function() end,
	is_muted = function() return false end,
}
package.loaded["src.view.sprites"] = {
	get = function() return nil end,
	size = function() return 100, 100 end,
	known = function() return false end,
	bundle = function() return nil end,
	load = function() return true end,
}
package.loaded["src.ui.text"] = {
	draw = function() end,
	clear = function() end,
	init = function() end,
	measure = function() return nil end,
}

local Save = require "src.save"
local TMP = "tmp/agent-match-save.json"
os.remove(TMP)
Save.PATH = TMP
Save.reset()

-- 假 Match：只记录回调与绑定对象，不下发任何网络消息。
local Fake = { instances = {} }
Fake.__index = Fake
local function fake_new(opts)
	local m = setmetatable({
		opts = opts or {},
		slot = 1,
		slots = 2,
		delay = 2,
		closed = false,
		updated = 0,
		readies = 0,
		bound = nil,
	}, Fake)
	Fake.instances[#Fake.instances + 1] = m
	return m
end
function Fake:bind(host)
	self.bound = host
	return self
end
function Fake:ready()
	self.readies = self.readies + 1
end
function Fake:update(dt)
	self.updated = self.updated + dt
end
function Fake:close()
	self.closed = true
end
package.loaded["src.net.match"] = { new = fake_new }

local SWITCH = nil
local app = {
	batch = fake_batch,
	switch = function(_, name, params)
		SWITCH = { name = name, params = params or {} }
		return {}
	end,
	top = function() return nil end,
}

-- 1) 联机页状态机 ---------------------------------------------------------
do
	SWITCH = nil
	local Scene = require "src.scenes.match"
	local scene = setmetatable({ name = "match" }, { __index = Scene })
	scene:enter(app)
	check("联机页 enter 不崩", scene.phase == "input")
	scene:frame(app, 0)

	scene:key(app, 65, 1) -- A
	scene:key(app, 66, 1) -- B
	scene:key(app, 67, 1) -- C
	scene:key(app, 57, 1) -- 9
	check("房间码接受 A-Z0-9", scene.room == "ABC9", scene.room)
	scene:key(app, 68, 1) -- D，第 5 位应被忽略
	check("房间码最多 4 位", scene.room == "ABC9", scene.room)
	scene:key(app, 259, 1) -- Backspace
	check("Backspace 删一位", scene.room == "ABC", scene.room)

	scene.room = "AB"
	scene:connect(app)
	check("不足 4 位不连接", scene.match == nil and scene.phase == "input")
	check("不足 4 位给提示", scene.toast ~= nil, tostring(scene.toast))

	scene.room = "ABCD"
	local before = #Fake.instances
	local m = scene:connect(app)
	check("连接创建 Match", m ~= nil and #Fake.instances == before + 1)
	check("连接地址有默认值", m and m.opts.url == "ws://127.0.0.1:9600", m and tostring(m.opts.url))
	check("连接中状态", scene.phase == "connecting", scene.phase)

	m.opts.on_welcome({ slot = 2, slots = 2 })
	check("welcome 后等待对端", scene.phase == "waiting", scene.phase)

	m.opts.on_start({ stage = 1018, seed = 424242 })
	check("start 切到战斗", SWITCH and SWITCH.name == "battle", SWITCH and SWITCH.name or "nil")
	check("战斗带 stage/seed", SWITCH and SWITCH.params.stage_id == 1018
		and SWITCH.params.seed == 424242, SWITCH and tostring(SWITCH.params.stage_id) or "nil")
	check("战斗带 Match 实例", SWITCH and SWITCH.params.match_client == m)
	check("联机开局跳过 tips", SWITCH and SWITCH.params.skip_tips == true)

	scene:leave(app)
	check("离开关闭连接", m.closed == true)

	-- 错误回调只改状态，不切场景
	SWITCH = nil
	local scene2 = setmetatable({ name = "match" }, { __index = Scene })
	scene2:enter(app)
	scene2.room = "WXYZ"
	local m2 = scene2:connect(app)
	m2.opts.on_error("boom")
	check("错误状态", scene2.phase == "error", scene2.phase)
	check("错误文案含原因", scene2.message:find("boom", 1, true) ~= nil, scene2.message)
	check("错误不自动切场景", SWITCH == nil)
	scene2:leave(app)
	check("错误后离开也关闭", m2.closed == true)
end

-- 2) 战斗接入联机 --------------------------------------------------------
do
	SWITCH = nil
	local Scene = require "src.scenes.battle"
	local m = fake_new { room = "ABCD" }
	m.slot = 2
	m.slots = 2
	m.delay = 2
	local scene = setmetatable({ name = "battle" }, { __index = Scene })
	local ok, err = pcall(function()
		scene:enter(app, {
			stage_id = 1018,
			seed = 424242,
			match = { delay = 2 },
			match_client = m,
			skip_tips = true,
		})
	end)
	check("联机战斗 enter 不崩", ok, tostring(err))
	check("seed 生效", scene.level and scene.level.seed == 424242,
		scene.level and tostring(scene.level.seed) or "nil")
	check("Host 绑定到 Match", m.bound == scene.host)
	check("战斗就绪发 ready", m.readies == 1, tostring(m.readies))
	check("Host 用服务端槽位", scene.host.lockstep.local_slot == 2,
		tostring(scene.host.lockstep.local_slot))
	check("Host 用服务端槽数", scene.host.lockstep.slots == 2,
		tostring(scene.host.lockstep.slots))
	check("Host 用服务端延迟", scene.host.lockstep.delay == 2,
		tostring(scene.host.lockstep.delay))
	check("联机开启合作分工", scene.host.coop == true)

	-- 启动预热：前 delay 帧（tick < 2）不需要对端输入；tick 2 开始缺包就卡帧。
	scene:frame(app, 0)
	scene:frame(app, 0)
	check("每帧推进 Match", m.updated > 0)
	check("预热帧正常推进", scene.match_waiting == false)
	local before_stall = scene.world.time
	scene:frame(app, 0)
	check("缺对端时卡帧", scene.match_waiting == true)
	check("卡帧不推进世界", scene.world.time == before_stall, tostring(scene.world.time))

	-- 补齐两端输入后正常推进
	local ls = scene.host.lockstep
	for tick = 0, 8 do
		ls.inputs[tick] = { [1] = {}, [2] = {} }
	end
	scene:frame(app, 0)
	check("输入齐后解除等待", scene.match_waiting == false)
	check("输入齐后世界推进", scene.world.time > 0, tostring(scene.world.time))

	-- 对端离开：不在网络回调里切场景，帧末统一收尾
	m.opts.on_peer_left(1)
	check("对端离开只打标记", scene.match_exit ~= nil, tostring(scene.match_exit))
	SWITCH = nil
	scene:frame(app, 0)
	check("对端离开切回联机页", SWITCH and SWITCH.name == "match", SWITCH and SWITCH.name or "nil")
	check("对端离开关闭连接", m.closed == true)
	check("清空 Match 引用", scene.match == nil)
end

-- 3) 联机结算按钮 --------------------------------------------------------
do
	local Scene = require "src.scenes.battle"
	local m = fake_new { room = "ABCD" }
	local scene = setmetatable({ name = "battle" }, { __index = Scene })
	scene:enter(app, { stage_id = 1018, match = { delay = 2 }, match_client = m, skip_tips = true })
	scene.world.state = "won"
	scene.rewarded = true
	local buttons = scene:ensure_result(app)
	check("联机结算返回联机", buttons[1].label == require("src.ui.i18n").t "battle.match_back",
		tostring(buttons[1].label))
	check("联机不提供下一关", #buttons == 2)
	scene:leave(app)
end

os.remove(TMP)
Save.reset()

if failures == 0 then
	print("\nMATCH SCENE OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
