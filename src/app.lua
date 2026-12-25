-- 应用外壳：场景栈、每帧分发、输入坐标转换与路由。
local Canvas = require "src.view.canvas"
local Clock = require "src.core.clock"
local config = require "src.config"
local perf = require "src.core.perf"
local assets = require "src.boot.assets"
local Save = require "src.save"
local platform = require "src.platform"
local Touch = require "src.ui.touch"

-- 触达尺寸按屏幕逻辑像素验收（Spec：至少 44、优先 48）：竖版按优先值 48 兜底，
-- 横版按硬指标 44 兜底（横版密排版式没有余量，1280×720 下按钮会从 48 长到 66 设计像素）。
local TOUCH_PREFER, TOUCH_MIN = 48, 44
-- 兜底上限（设计像素）：版式能吸收的最大行高。竖版 120 = 360×800 恰好 48 逻辑像素，
-- 横版 66 = 1280×720 恰好 44 逻辑像素——两个都是 Spec 的验收视口，tests/touch_targets.lua
-- 在这两个值上逐场景验过不重叠。比验收视口更小的窗口（横版手机 800×360 只有 scale 0.333，
-- 需要 132 设计像素）版式排不下，硬长会让整页错位、点不到原来的按钮；那种窗口要另一套
-- 响应式版式，不在本 Spec 的验收范围内，这里封顶保证仍然可操作。
local TOUCH_CAP_PORTRAIT, TOUCH_CAP_LANDSCAPE = 120, 66

local App = {}
App.__index = App

local M = {}

function M.new(args)
	local self = setmetatable({}, App)
	self.args = args
	self.batch = args.batch
	self.canvas = Canvas.new(args.width, args.height)
	self.clock = Clock.new(1 / 60)
	perf.enable(os.getenv("PVZ_DEBUG") ~= nil or os.getenv("PVZ_PERF") ~= nil)
	self.stack = {}
	self.display_mode = Save.display_mode()
	platform.display_mode(self.display_mode)
	self.mouse = { x = args.width / 2, y = args.height / 2, dx = 960, dy = 540 }
	self.cb = {}
	self:bind()
	return self
end

function App:top()
	return self.stack[#self.stack]
end

-- 没有竖版设计的复杂场景暂留横版；模式偏好不因兜底被覆盖。
function App:configure_canvas(scene)
	local portrait = self.display_mode == "portrait" and scene and scene.portrait_layout
	if portrait and scene.portrait_supported then
		portrait = scene:portrait_supported()
	end
	local w, h = config.design.w, config.design.h
	if portrait then
		w, h = require("src.view.portrait_metrics").design(self.canvas.w, self.canvas.h)
	end
	self.canvas:set_design(w, h)
	self.portrait = portrait and true or false
	local scale = self.canvas.scale or 0
	local want = scale > 0 and math.ceil((portrait and TOUCH_PREFER or TOUCH_MIN) / scale) or 0
	Touch.min = math.min(want, portrait and TOUCH_CAP_PORTRAIT or TOUCH_CAP_LANDSCAPE)
end

function App:set_display_mode(mode)
	if mode ~= "landscape" and mode ~= "portrait" then return false end
	Save.set("display_mode", mode)
	self.display_mode = mode
	platform.display_mode(mode)
	-- 重排可能构建材质或让出，留在帧任务做；输入不能进入半初始化布局。
	self.layout_pending = true
	return true
end

function App:push(name, params)
	local def = require("src.scenes." .. name)
	local scene = setmetatable({ name = name, params = params or {} }, { __index = def })
	self.stack[#self.stack + 1] = scene
	self:activate(scene)
	return scene
end

function App:pop()
	if #self.stack < 2 then return end
	local top = self:top()
	if top.leave then top:leave(self) end
	self.stack[#self.stack] = nil
	self.layout_pending, self.resume_pending = true, true
end

-- 切换场景（当前场景出栈，新场景入栈）
-- 资源门控：Web 等文件下载，Android 从 APK 按需装包。
-- 全量加载时 assets.level_need 返回 nil，直接 enter。
function App:switch(name, params)
	local top = self:top()
	if top then
		if top.leave then
			top:leave(self)
		end
		self.stack[#self.stack] = nil
	end

	local def = require("src.scenes." .. name)
	local scene = setmetatable({ name = name, params = params or {} }, { __index = def })
	self.stack[#self.stack + 1] = scene
	self:activate(scene)
	return scene
end

-- 资源就绪后的「装包 + enter」一律留给帧任务做，不在输入回调里直接做：
-- assets.install 里的 load_sprites 会给渲染服务发消息并让出；在输入回调里让出时，
-- 主循环会继续跑「还没 enter 的场景帧」（world / lists 全是 nil）→ 每帧抛错，
-- Web 上表现为点选关入口后整页卡死。这里只登记 gate / pending。
function App:activate(scene)
	local need = scene.preload and scene:preload(scene.params)
	local gate = assets.gate(need)
	if gate then
		gate.need = need
		scene.gate = gate
		-- 等待资源期间先按目标场景的版式重排画布：加载进度界面（src/ui/progress.lua）
		-- 跟随当前画布尺寸，不先切版式的话，竖版进关卡时面板还停在上一场景的横版坐标上。
		self:configure_canvas(scene)
		return
	end
	if need then
		-- 文件已在本地，但图集仍可能要异步装载（第一次进这个包）
		scene.pending = need
		self:configure_canvas(scene)
		return
	end
	self:run_enter(scene)
end

-- enter 自己也可能让出：audio.music / audio.play 走 ltask.call（跨服务消息），
-- 让出期间主循环会跑下一帧，而场景字段（backdrop / lists / world）还没赋值 → 每帧
-- 抛 nil。所以 enter 期间打上 entering 标记，帧与输入都跳过，resume 后清掉。
function App:run_enter(scene)
	if not scene.enter then
		return
	end
	self:configure_canvas(scene)
	scene.entering = true
	-- pcall 只为保证出错时也清掉 entering（否则场景永远不画、只留一条错误日志）
	local ok, err = pcall(scene.enter, scene, self, scene.params)
	scene.entering = nil
	if not ok then
		error(err, 0)
	end
end

-- 挂起帧：返回 true 表示这一帧被门控占用（不跑场景逻辑）
function App:gate_frame(scene)
	local gate = scene.gate
	if gate then
		local state = gate:update(self.clock.step)
		if state == "waiting" then
			gate:draw(self.batch)
			return true
		end
		scene.gate = nil
		-- install 会让出，这段时间输入不能落到还没 enter 的场景上
		scene.entering = true
		assets.install(gate.need)
		scene.entering = nil
		if state == "timeout" then
			-- 一次超时只计一次；连续 PVZ_STREAM_STRIKES 次才全局降级，
			-- 避免一次网络抖动把整局都变成「缺资源模式」
			local degraded = assets.note_timeout()
			print(("[ASSETS] 等待超时（%s），先按缺资源进场景%s"):format(
				tostring(gate.label), degraded and "，已降级" or ""))
		else
			assets.note_ready()
		end
		-- 超时也可能装了部分已就绪的包，等下一帧上传完图集页再进场景。
		scene.settle = true
		return true
	end
	if scene.pending then
		local need = scene.pending
		scene.pending = nil
		scene.entering = true
		assets.install(need)
		scene.entering = nil
		-- 图集页上传发生在下一帧 render.frame 开头，隔一帧再 enter
		scene.settle = true
		return true
	end
	if scene.entering then
		-- install 让出期间万一有帧挤进来：什么都别跑
		return true
	end
	if scene.settle then
		scene.settle = nil
		self:run_enter(scene)
		return true
	end
	return false
end

function App:bind()
	local function top_call(fn, ...)
		local top = self:top()
		-- 资源门控/装包期间场景还没 enter（字段都是 nil），别把输入丢给半初始化的场景
		if not self.layout_pending and top and not top.gate and not top.pending and not top.entering and not top.settle and top[fn] then
			return top[fn](top, self, ...)
		end
	end

	self.cb.frame = function()
		self:frame()
	end
	self.cb.key = function(code, state)
		top_call("key", code, state)
	end
	self.cb.mouse_move = function(x, y)
		self:mouse_move(x, y)
	end
	self.cb.mouse_button = function(button, state)
		local x, y = self.mouse.dx, self.mouse.dy
		local w, h = self.canvas.dw, self.canvas.dh
		-- 装饰留边不接收按下，松开仍交给场景清理按住的控件。
		if state == 1 and (x < 0 or x >= w or y < 0 or y >= h) then
			return
		end
		top_call("mouse_button", button, state, x, y)
	end
	self.cb.mouse_scroll = function(y, x)
		top_call("mouse_scroll", y, x)
	end

	-- 触屏：sokol 把单指触摸单独发成 touch_begin/moved/end，且已经 preventDefault 掉
	-- （浏览器不会再补发兼容鼠标事件），而场景只认鼠标。移动端没有 hover，手指第一次
	-- 落点就是「移到这里」：按下前补一次 move，抬起时再 move 一次（松手位置可能和最后
	-- 一次 moved 不同）。Soluna 两种输入都用窗口逻辑坐标，按键状态用整数 1/0。
	self.cb.touch_begin = function(x, y)
		self:mouse_move(x, y)
		self.cb.mouse_button(0, 1)
	end
	self.cb.touch_moved = self.cb.mouse_move
	self.cb.touch_end = function(x, y)
		self:mouse_move(x, y)
		self.cb.mouse_button(0, 0)
	end
	self.cb.touch_cancelled = function()
		-- 系统中断时在界面外松开，避免触发点击或把拖动中的滑条移到最左端。
		top_call("mouse_button", 0, 0, -1, -1)
	end

	self.cb.window_resize = function(w, h)
		-- Soluna 的窗口尺寸与输入坐标都已换算为逻辑像素。
		self.canvas:resize(w, h)
		self:mouse_move(self.mouse.x, self.mouse.y)
		local top = self:top()
		if top and top.relayout then
			self.layout_pending = true
		else
			top_call("window_resize", w, h)
		end
	end
end

function App:callbacks()
	return self.cb
end

local FRAME_MS = tonumber(os.getenv("PVZ_FRAME_MS") or "") -- 调帧率：每帧最小间隔（毫秒），用于排查渲染时序问题
-- 排查用：逐帧打点，定位“卡在第几帧 / 卡在 finish_ 还是场景里”
local FRAME_TRACE = os.getenv("PVZ_FRAME_TRACE") ~= nil
local frame_n = 0

local function frame_limit()
	if not FRAME_MS or FRAME_MS <= 0 then
		return
	end
	local start = os.clock()
	while (os.clock() - start) * 1000 < FRAME_MS do end
end

-- BGM 可能比场景晚到（Web 边玩边下把音频放在后台层）：每帧给它一次重试机会。
-- 用 package.loaded 取模块：测试里的替身没有 tick，未加载时也不存在，直接跳过。
-- dt 传「每帧步长」：audio 用它累计重试间隔与时间窗。Clock:tick() 返回的是累计时间，
-- 拿它当 dt 会让重试窗口按平方级缩水（600s 的窗口几秒就跑完）。
local function tick_audio(dt)
	local audio = package.loaded["src.audio.audio"]
	if audio and audio.tick then
		audio.tick(dt)
	end
end

function App:frame()
	frame_limit()
	perf.begin_frame()
	-- 跨线程写入探针只在前几秒跑一次（见 src/boot/assets.lua 的 M.tick）
	assets.tick()
	local t = self.clock:tick()
	local top = self:top()
	if top then
		if self.layout_pending and not top.entering and not top.gate and not top.pending and not top.settle then
			top.entering = true
			local ok, err = pcall(function()
				self:configure_canvas(top)
				if top.relayout then top:relayout(self) end
				if self.resume_pending and top.resume then top:resume(self) end
			end)
			top.entering = nil
			if not ok then error(err, 0) end
			self.layout_pending, self.resume_pending = nil, nil
			self:mouse_move(self.mouse.x, self.mouse.y)
		end
		self.canvas:begin_(self.batch)
		if not self:gate_frame(top) then
			top:frame(self, t)
			if FRAME_TRACE then
				print(("[FRAME] %d scene=%s after-scene t=%.2f"):format(frame_n, top.name or "?", t))
			end
		end
		self.canvas:finish_(self.batch)
		tick_audio(self.clock.step)
	end
	if FRAME_TRACE then
		frame_n = frame_n + 1
		print(("[FRAME] %d done t=%.2f"):format(frame_n, t))
	end
	perf.end_frame()
end

function App:mouse_move(x, y)
	self.mouse.x, self.mouse.y = x, y
	self.mouse.dx, self.mouse.dy = self.canvas:to_design(x, y)
	local top = self:top()
	if not self.layout_pending and top and not top.gate and not top.pending and not top.entering and not top.settle and top.mouse_move then
		top:mouse_move(self, self.mouse.dx, self.mouse.dy)
	end
end

return M
