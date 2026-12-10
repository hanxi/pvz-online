-- 帧内分段计时（纯 Lua，禁止 require "soluna"，可无头测试）。
-- 用途：PVZ_DEBUG / PVZ_PERF 时把 cpu 指标并进 [STATE]，为后续性能门禁提供基线。
-- 口径：os.clock 是进程 CPU 时间（不是墙钟），这里只统计主循环占用，不含等待垂直同步。
local M = {}

local enabled = false

-- name -> { last, total, n, max }
local sections = {}
-- 滑动窗口：最近 N 帧的整帧耗时
local WINDOW = 240
local window = {}
local window_n = 0
local window_i = 0

local frame_start = 0
local frame_seconds = 0

function M.enable(on)
	enabled = on and true or false
	return enabled
end

function M.on()
	return enabled
end

function M.begin_frame()
	if not enabled then
		return
	end
	frame_start = os.clock()
end

function M.end_frame()
	if not enabled then
		return
	end
	frame_seconds = os.clock() - frame_start
	window_i = window_i % WINDOW + 1
	window[window_i] = frame_seconds
	if window_n < WINDOW then
		window_n = window_n + 1
	end
end

function M.begin(name)
	if not enabled then
		return
	end
	local s = sections[name]
	if not s then
		s = { last = 0, total = 0, n = 0, max = 0 }
		sections[name] = s
	end
	s.start = os.clock()
end

function M.finish(name)
	if not enabled then
		return
	end
	local s = sections[name]
	if not s or not s.start then
		return
	end
	local dt = os.clock() - s.start
	s.start = nil
	s.last = dt
	s.total = s.total + dt
	s.n = s.n + 1
	if dt > s.max then
		s.max = dt
	end
end

-- 毫秒；name 省略时返回整帧
function M.ms(name)
	if name then
		local s = sections[name]
		return s and (s.last * 1000) or 0
	end
	return frame_seconds * 1000
end

function M.avg_ms(name)
	if not name then
		local sum = 0
		for i = 1, window_n do
			sum = sum + window[i]
		end
		return window_n > 0 and (sum / window_n * 1000) or 0
	end
	local s = sections[name]
	if not s or s.n == 0 then
		return 0
	end
	return s.total / s.n * 1000
end

function M.max_ms(name)
	if not name then
		local m = 0
		for i = 1, window_n do
			if window[i] > m then
				m = window[i]
			end
		end
		return m * 1000
	end
	local s = sections[name]
	return s and (s.max * 1000) or 0
end

-- 供 [STATE] 使用的一行摘要：cpu=1.23 avg=1.40 max=3.20 logic=0.20 draw=1.00
function M.format()
	if not enabled then
		return ""
	end
	local parts = {
		("cpu=%.2f"):format(M.ms() + 0),
		("avg=%.2f"):format(M.avg_ms()),
		("max=%.2f"):format(M.max_ms()),
	}
	local names = {}
	for name in pairs(sections) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		parts[#parts + 1] = ("%s=%.2f"):format(name, M.ms(name))
	end
	return table.concat(parts, " ")
end

function M.reset()
	sections = {}
	window = {}
	window_n = 0
	window_i = 0
	frame_seconds = 0
end

return M
