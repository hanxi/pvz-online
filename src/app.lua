-- 应用外壳：场景栈、每帧分发、输入坐标转换与路由。
local Canvas = require "src.view.canvas"
local Clock = require "src.core.clock"
local perf = require "src.core.perf"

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
	self.mouse = { x = args.width / 2, y = args.height / 2, dx = 960, dy = 540 }
	self.cb = {}
	self:bind()
	return self
end

function App:top()
	return self.stack[#self.stack]
end

-- 切换场景（当前场景出栈，新场景入栈）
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
	if scene.enter then
		scene:enter(self, scene.params)
	end
	return scene
end

function App:bind()
	local function top_call(fn, ...)
		local top = self:top()
		if top and top[fn] then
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
		top_call("mouse_button", button, state, self.mouse.dx, self.mouse.dy)
	end
	self.cb.mouse_scroll = function(y, x)
		top_call("mouse_scroll", y, x)
	end
	self.cb.window_resize = function(w, h)
		self.canvas:resize(w, h)
		top_call("window_resize", w, h)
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

function App:frame()
	frame_limit()
	perf.begin_frame()
	local t = self.clock:tick()
	local top = self:top()
	if top then
		self.canvas:begin_(self.batch)
		top:frame(self, t)
		if FRAME_TRACE then
			print(("[FRAME] %d scene=%s after-scene t=%.2f"):format(frame_n, top.name or "?", t))
		end
		self.canvas:finish_(self.batch)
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
	if top and top.mouse_move then
		top:mouse_move(self, self.mouse.dx, self.mouse.dy)
	end
end

return M