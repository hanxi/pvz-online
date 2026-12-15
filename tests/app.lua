-- App 外壳的资源门控时序（纯 Lua）。
-- 回归点：assets.install 里的 load_sprites 会给渲染服务发消息并让出；如果这发生在
-- 输入回调里（点「开始游戏」→ App:switch → activate），主循环会继续跑「还没 enter
-- 的场景帧」，场景字段（world / lists）全是 nil → 每帧抛错，Web 上整页卡死。
-- 这里用一个「install 期间再跑一帧」的钩子把那个并发窗口确定性地复现出来。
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

-- 假 batch：Canvas:begin_/finish_ 只会调 layer
local batch = {
	layer = function() end,
	add = function() end,
}

-- 假资源门控：gate 由用例指定，install 可挂「让出期间继续跑帧」的钩子
local assets = {
	enabled = true,
	degraded = false,
	installs = 0,
	next_gate = nil,
	install_hook = nil,
}
function assets.tick() end
function assets.note_ready() end
function assets.note_timeout() return false end
function assets.gate()
	return assets.next_gate
end
function assets.install(need)
	assets.installs = assets.installs + 1
	assets.last_need = need
	if assets.install_hook then
		assets.install_hook()
	end
end
package.loaded["src.boot.assets"] = assets

-- 事件记录：enter 之前跑 frame / 收输入都记成违约
local LOG = {}
local function log_add(what)
	LOG[#LOG + 1] = what
end
local function log_has(what)
	for _, item in ipairs(LOG) do
		if item == what then
			return true
		end
	end
	return false
end
local function log_count(what)
	local n = 0
	for _, item in ipairs(LOG) do
		if item == what then
			n = n + 1
		end
	end
	return n
end

-- 假场景：进入前/后各记一笔，断言用
local def = {}
function def:preload()
	return def.need
end
function def:enter()
	self.entered = true
	log_add("enter")
end
function def:frame()
	if not self.entered then
		log_add("frame-before-enter")
	end
	log_add("frame")
end
function def:mouse_button()
	log_add("input")
end
function def:mouse_move()
	log_add("move")
end
package.loaded["src.scenes.__probe"] = def

local App = require "src.app"

local function new_app()
	return App.new({ batch = batch, width = 1280, height = 720 })
end

local function reset()
	LOG = {}
end

-- 1) 文件都在本地（gate 为 nil）：install 仍可能让出，enter 必须留给帧任务
do
	reset()
	local app = new_app()
	def.need = { files = { "build/atlas/battle_00.dl" }, bundles = { "battle_00" }, label = "x" }
	assets.next_gate = nil
	assets.installs = 0
	-- 模拟让出：install 里主循环又跑了一帧（旧代码在 switch 里就会触发）
	assets.install_hook = function()
		app:frame()
	end
	local scene = app:switch("__probe")

	check("gate 为 nil 时 activate 不内联 enter", not scene.entered)
	check("activate 阶段不装包", assets.installs == 0, tostring(assets.installs))

	app:frame() -- pending → install → settle
	assets.install_hook = nil
	check("install 只跑一次", assets.installs == 1, tostring(assets.installs))
	check("install 让出期间没跑场景帧", not log_has("frame-before-enter"), table.concat(LOG, ","))
	check("install 当帧还不 enter", not scene.entered)

	app:frame() -- settle → enter
	check("下一帧 enter", scene.entered == true)
	check("enter 当帧仍不跑场景 frame", log_count("frame") == 0, table.concat(LOG, ","))

	app:frame()
	check("enter 之后才开始跑场景 frame", log_count("frame") == 1, table.concat(LOG, ","))
end

-- 2) 门控放行（waiting → ready）：install 在帧任务里，输入与场景帧都不许挤进来
do
	reset()
	local app = new_app()
	local gate = {
		label = "等资源",
		done = 0,
		total = 1,
		update = function()
			return "ready"
		end,
		draw = function() end,
	}
	def.need = { files = { "a" }, bundles = { "b" }, label = "等资源" }
	assets.next_gate = gate
	assets.installs = 0
	local scene = app:switch("__probe")
	check("有待等文件时挂 gate", scene.gate == gate)
	check("挂 gate 期间不 enter", not scene.entered)

	assets.install_hook = function()
		app:frame()
		app.cb.mouse_button(0, 1)
	end
	app:frame() -- gate ready → install → settle
	assets.install_hook = nil
	check("放行后 install 一次", assets.installs == 1, tostring(assets.installs))
	check("install 期间不跑场景帧", not log_has("frame-before-enter"), table.concat(LOG, ","))
	check("install 期间丢弃输入", not log_has("input"), table.concat(LOG, ","))

	app:frame()
	check("隔一帧后 enter", scene.entered == true)
end

-- 3) pending 期间输入直接丢弃（点完就开始装包，鼠标还没松开也不该打到新场景）
do
	reset()
	local app = new_app()
	def.need = { files = { "a" }, bundles = { "b" }, label = "x" }
	assets.next_gate = nil
	assets.installs = 0
	app:switch("__probe")
	app.cb.mouse_button(0, 0)
	app.cb.mouse_move(100, 100)
	check("pending 期间输入丢弃", not log_has("input") and not log_has("move"), table.concat(LOG, ","))
end

-- 4) native / PVZ_STREAM=0：need 为 nil，保持原来的同步 enter
do
	reset()
	local app = new_app()
	def.need = nil
	assets.next_gate = nil
	assets.installs = 0
	local scene = app:switch("__probe")
	check("need=nil 时同步 enter", scene.entered == true)
	check("need=nil 时不调 install", assets.installs == 0, tostring(assets.installs))
	app:frame()
	check("之后的帧正常跑", log_count("frame") == 1, table.concat(LOG, ","))
end

-- 5) enter 自己让出（audio.music / audio.play 走 ltask.call 的跨服务消息）：
--    让出期间场景字段还没赋值，帧与输入都必须跳过
--    （旧代码在设置页 frame 里对 self.backdrop 索引 nil 报错）
do
	reset()
	local app = new_app()
	local ydef = {}
	function ydef:enter()
		self.stage = "started"
		log_add("enter")
		coroutine.yield() -- 模拟 audio.music 的跨服务调用
		self.stage = "done"
		log_add("enter-done")
	end
	function ydef:frame()
		if self.stage ~= "done" then
			log_add("frame-before-enter")
		end
		log_add("frame")
	end
	function ydef:mouse_button()
		log_add("input")
	end
	package.loaded["src.scenes.__yield_probe"] = ydef

	local co = coroutine.create(function()
		return app:switch("__yield_probe")
	end)
	coroutine.resume(co)
	local scene = app:top()
	check("enter 让出时 switch 挂起", coroutine.status(co) == "suspended")
	check("让出期间打 entering 标记", scene.entering == true)

	app:frame()
	app.cb.mouse_button(0, 1)
	check("enter 让出期间不跑场景帧", not log_has("frame"), table.concat(LOG, ","))
	check("enter 让出期间丢弃输入", not log_has("input"), table.concat(LOG, ","))

	coroutine.resume(co)
	check("resume 后 enter 跑完", log_has("enter-done"), table.concat(LOG, ","))
	check("resume 后清掉 entering", scene.entering == nil)

	app:frame()
	check("enter 完成后才跑场景帧",
		log_count("frame") == 1 and not log_has("frame-before-enter"), table.concat(LOG, ","))
	package.loaded["src.scenes.__yield_probe"] = nil
end

-- 6) 触屏：sokol 把单指触摸单独发成 touch_begin/moved/end（已经 preventDefault，
--    浏览器不会补发兼容鼠标事件），而场景只认鼠标 —— 移动端不翻译就是“点了没反应”
do
	reset()
	local app = new_app()
	def.need = nil
	assets.next_gate = nil
	app:switch("__probe")

	app.cb.touch_begin(640, 360)
	check("触摸按下：先移到落点，再按下",
		log_count("move") == 1 and log_count("input") == 1, table.concat(LOG, ","))
	check("触点按窗口 → 设计坐标换算",
		math.abs(app.mouse.dx - 960) < 1e-6 and math.abs(app.mouse.dy - 540) < 1e-6,
		("%s,%s"):format(tostring(app.mouse.dx), tostring(app.mouse.dy)))

	app.cb.touch_moved(600, 400)
	check("触摸拖动 = 鼠标移动",
		log_count("move") == 2 and log_count("input") == 1, table.concat(LOG, ","))

	app.cb.touch_end(600, 400)
	check("触摸抬起：补一次移动后松开",
		log_count("move") == 3 and log_count("input") == 2, table.concat(LOG, ","))

	app.cb.touch_begin(700, 300)
	app.cb.touch_cancelled(700, 300)
	check("触摸被系统打断也补松开", log_count("input") == 4, table.concat(LOG, ","))
end

-- 只统计回调次数会漏掉状态类型错误：用真实按钮验证按下和点击。
do
	package.loaded["soluna.material.quad"] = {}
	package.loaded["src.ui.text"] = {}
	local Button = require "src.ui.button"
	local clicks = 0
	local button = Button.new {
		x = 400, y = 240, w = 160, h = 80,
		on_click = function() clicks = clicks + 1 end,
	}
	local app = new_app()
	local scene = app:switch("__probe")
	function scene:mouse_button(_, key, state, x, y)
		return button:mouse_button(key, state, x, y)
	end

	local cb = app:callbacks()
	cb.touch_begin(320, 180)
	check("手指落在按钮上时进入按下态", button.pressed and clicks == 0)
	cb.touch_end(320, 180)
	check("原地抬手只点击一次", not button.pressed and clicks == 1)
	clicks = 0
	cb.touch_begin(320, 180)
	cb.touch_end(640, 360)
	check("在按钮外抬手不点击", not button.pressed and clicks == 0)
	cb.touch_begin(320, 180)
	cb.touch_cancelled(320, 180)
	check("系统取消清除按下态且不点击", not button.pressed and clicks == 0)
	clicks = 0
	cb.mouse_move(320, 180)
	cb.mouse_button(0, 1)
	cb.mouse_button(0, 0)
	check("鼠标仍可正常点击", clicks == 1)
end

-- 7) 帧任务给 audio 的 dt 必须是「每帧步长」：Clock:tick() 返回的是累计时间，
--    误把累计值传下去会让重试间隔/时间窗按平方级缩水（600s 的窗口几秒就耗尽），
--    弱网下 BGM 晚到就又永久静音了。
do
	local DT = {}
	package.loaded["src.audio.audio"] = {
		tick = function(dt) DT[#DT + 1] = dt end,
	}
	reset()
	local app = new_app()
	def.need = nil
	assets.next_gate = nil
	app:switch("__probe")
	app:frame()
	app:frame()
	app:frame()
	local step = app.clock.step
	check("audio.tick 每帧收到固定步长",
		#DT == 3 and DT[1] == step and DT[2] == step and DT[3] == step,
		("%s"):format(table.concat(DT, ",")))
	package.loaded["src.audio.audio"] = nil
end

do
	reset()
	local app = new_app()
	def.need = nil
	assets.next_gate = nil
	local scene = app:switch("__probe")
	local hits = {}
	function scene:mouse_button(_, _, state, x)
		hits[#hits + 1] = { state = state, x = x }
	end
	app.cb.mouse_move(300, 200)
	app.cb.window_resize(1720, 720)
	app.cb.mouse_button(0, 1)
	check("切换超宽屏后鼠标仍按居中的画布坐标命中",
		hits[1] and math.abs(hits[1].x - 120) < 1e-6 and log_count("move") == 2)
	app.cb.mouse_move(100, 200)
	app.cb.mouse_button(0, 0)
	app.cb.mouse_button(0, 1)
	check("装饰留边只传递松开事件供控件清理", #hits == 2 and hits[2].state == 0 and hits[2].x < 0)
end

print("")
if failures > 0 then
	print(("FAILED: %d 项"):format(failures))
	os.exit(1)
end
print("all app gate tests passed")
