-- 固定步进逻辑时钟：60Hz，逻辑时间只由帧数推导。
-- 注意：soluna 无墙钟 API，os.clock 是 CPU 时间（实测会偏差很大），
-- 所以时间轴一律用帧数，不用 os.clock。
local Clock = {}
Clock.__index = Clock

function Clock.new(step)
	return setmetatable({
		step = step or 1 / 60,
		frame = 0,
		time = 0,
	}, Clock)
end

function Clock:tick()
	self.frame = self.frame + 1
	self.time = self.frame * self.step
	return self.time
end

return Clock