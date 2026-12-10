-- 骨骼动画逐帧导出器：把 gen/rigs/<Key>.lua 按 src/view/rig.lua 的绘制语义
-- 采样成「每帧每部件的最终绘制参数」，供 tools/anim_review.py 离线渲染与审核。
--
-- 用法: lua tools/anim_review.lua [--fps N] [--states idle,walk] [Key ...]
-- 输出: TSV 到 stdout（见下方 print 的格式说明）；不改游戏、不需要引擎。
--
-- 与 src/view/rig.lua 的一致性：采样（sample_lerp/sample_step）、世界变换、
-- 根节点作锚点、显隐沿父链传播、换图后按新 sprite 尺寸/pivot、非均匀缩放走
-- ext 材质的分支判定，全部照抄。改 rig.lua 的这几处语义时必须同步本文件，
-- 否则审核结果与实机不符。
local FPS = 15
local only_states = nil
local keys = {}

local i = 1
while i <= #arg do
	local a = arg[i]
	if a == "--fps" then
		i = i + 1
		FPS = tonumber(arg[i]) or FPS
	elseif a == "--states" then
		i = i + 1
		only_states = {}
		for name in arg[i]:gmatch("[^,]+") do
			only_states[name] = true
		end
	else
		keys[#keys + 1] = a
	end
	i = i + 1
end

local rigs = dofile("gen/rigs.lua")
if #keys == 0 then
	for k in pairs(rigs) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
end

local PLANT_HEIGHT = 118   -- src/view/actors.lua
local ZOMBIE_HEIGHT = 190
local DEG = math.pi / 180

local function lerp(a, b, u)
	return a + (b - a) * u
end

local function sample_lerp(keys_, t, dims)
	local n = #keys_
	if n == 0 then
		return nil
	end
	if n == 1 or t <= keys_[1][1] then
		return keys_[1]
	end
	if t >= keys_[n][1] then
		return keys_[n]
	end
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if keys_[mid][1] <= t then
			lo = mid
		else
			hi = mid
		end
	end
	local a, b = keys_[lo], keys_[hi]
	local span = b[1] - a[1]
	local u = span > 0 and (t - a[1]) / span or 0
	if dims == 1 then
		return { t, lerp(a[2], b[2], u) }
	end
	return { t, lerp(a[2], b[2], u), lerp(a[3], b[3], u) }
end

local function sample_step(keys_, t)
	local n = #keys_
	if n == 0 then
		return nil
	end
	if t <= keys_[1][1] then
		return keys_[1]
	end
	local v = keys_[1]
	for _, k in ipairs(keys_) do
		if k[1] <= t then
			v = k
		else
			break
		end
	end
	return v
end

local function prepare_clips(data)
	if data.prepared then
		return
	end
	for _, clip in pairs(data.clips) do
		local by_part = {}
		for i = 1, #data.parts do
			local ch = clip.pos and clip.pos[i]
			local rot = clip.rot and clip.rot[i]
			local scl = clip.scale and clip.scale[i]
			local act = clip.active and clip.active[i]
			local spr = clip.sprites and clip.sprites[i]
			local srt = clip.sort and clip.sort[i]
			if ch or rot or scl or act or spr or srt then
				by_part[i] = { pos = ch, rot = rot, scale = scl, active = act, sprite = spr, sort = srt }
			end
		end
		clip.by_part = by_part
	end
	data.prepared = true
end

local function dump_state(data, state, clip_name, unit)
	local parts = data.parts
	local clip = data.clips[clip_name]
	if not clip or (clip.len or 0) <= 0 then
		return
	end
	print(string.format("STATE\t%s\t%s\t%s\t%.6f", data.key, state, clip_name, clip.len))
	local by_part = clip.by_part
	local nframes = math.max(2, math.floor(clip.len * FPS + 0.5))
	for f = 0, nframes - 1 do
		local t = math.min(clip.len * f / (nframes - 1), clip.len)
		if f == nframes - 1 then
			t = clip.len
		end
		-- 姿态：先回 prefab 默认，再按本 clip 通道覆盖
		local pos, rot, sc, active, sprite, sort = {}, {}, {}, {}, {}, {}
		for i = 1, #parts do
			local p = parts[i]
			active[i] = p.active
			sprite[i] = p.sprite
			sort[i] = p.order
		end
		if by_part then
			for i, ch in pairs(by_part) do
				if ch.pos then
					local v = sample_lerp(ch.pos, t, 2)
					if v then pos[i] = { v[2], v[3] } end
				end
				if ch.rot then
					local v = sample_lerp(ch.rot, t, 1)
					if v then rot[i] = v[2] * DEG end
				end
				if ch.scale then
					local v = sample_lerp(ch.scale, t, 2)
					if v then sc[i] = { v[2], v[3] } end
				end
				if ch.active then
					local v = sample_step(ch.active, t)
					if v then active[i] = v[2] >= 0.5 end
				end
				if ch.sprite then
					local v = sample_step(ch.sprite, t)
					if v and v[2] > 0 then sprite[i] = v[2] end
				end
				if ch.sort then
					local v = sample_step(ch.sort, t)
					if v then sort[i] = v[2] end
				end
			end
		end

		local world_cache = {}
		local function world(idx)
			local c = world_cache[idx]
			if c then return c end
			local p = parts[idx]
			local bx, by, brot, bsx, bsy = 0, 0, 0, 1, 1
			if p.parent and p.parent > 0 then
				local bw = world(p.parent)
				bx, by, brot, bsx, bsy = bw[1], bw[2], bw[3], bw[4], bw[5]
			end
			local lx, ly = p.pos[1], p.pos[2]
			if idx == 1 then
				lx, ly = 0, 0
			elseif pos[idx] then
				lx, ly = pos[idx][1], pos[idx][2]
			end
			local lrot = idx == 1 and 0 or (rot[idx] or 0)
			local s = sc[idx]
			local lsx = s and s[1] or p.scale[1]
			local lsy = s and s[2] or p.scale[2]
			local cc, ss = math.cos(brot), math.sin(brot)
			local w = {
				bx + cc * lx * bsx - ss * ly * bsy,
				by + ss * lx * bsx + cc * ly * bsy,
				brot + lrot,
				bsx * lsx,
				bsy * lsy,
			}
			world_cache[idx] = w
			return w
		end

		local function chain_active(idx)
			if active[idx] == false then return false end
			local parent = parts[idx].parent
			if parent and parent > 0 and parent ~= idx then
				return chain_active(parent)
			end
			return true
		end

		local order = {}
		for i = 1, #parts do order[i] = i end
		table.sort(order, function(a, b)
			local oa, ob = sort[a], sort[b]
			if oa == ob then return a < b end
			return oa < ob
		end)

		print(string.format("FRAME\t%s\t%s\t%d\t%.6f", data.key, state, f, t))
		local foot = data.foot or 0
		local oy = foot * unit
		for k = 1, #order do
			local i = order[k]
			local p = parts[i]
			local sid = sprite[i]
			if sid and sid > 0 and p.w > 0 and chain_active(i) then
				local meta = data.sprites and data.sprites[sid]
				local sw, sh, spx, spy = p.w, p.h, p.px, p.py
				-- f = 屏上尺寸 / 贴图像素（图集按屏占比裁过分辨率，> 1）。必须和 rig.lua
				-- 一样乘进缩放，否则贴图裁得越小画得越小（曾整体缩成 1/f）。
				local f = 1
				if meta then
					sw, sh, spx, spy, f = meta[1], meta[2], meta[3], meta[4], meta[5] or 1
				end
				local w = world(i)
				local ax, ay = math.abs(w[4]), math.abs(w[5])
				local s = (ax + ay) * 0.5
				local ls = s * unit / 100 * f
				local nonuniform = math.abs(ax - ay) > 0.02 * math.max(ax, ay)
				local gx, gy = 1, 1
				if nonuniform then
					-- 走 ext 材质：几何按 per-axis 缩放，层缩放只保留 unit/100
					gx, gy = ax * f, ay * f
					ls = unit / 100
				end
				print(string.format(
					"PART\t%d\t%s\t%d\t%d\t%.4f\t%.4f\t%.6f\t%.6f\t%.6f\t%.6f\t%d\t%d\t%.4f\t%.4f\t%d",
					i, p.name, sid, sort[i],
					0 + w[1] * unit, oy - w[2] * unit, -w[3], ls, gx, gy,
					sw, sh, spx, spy, p.parent or 0))
			end
		end
	end
end

for _, key in ipairs(keys) do
	local info = rigs[key]
	if not info then
		io.stderr:write("unknown rig: " .. key .. "\n")
	else
		local ok, data = pcall(dofile, "gen/rigs/" .. key .. ".lua")
		if not ok or type(data) ~= "table" then
			io.stderr:write("cannot load rig data: " .. key .. "\n")
		else
			prepare_clips(data)
			data.key = key
			local height = info.height or 1
			local unit = (info.kind == "zombies" and ZOMBIE_HEIGHT or PLANT_HEIGHT) / height
			print(string.format("RIG\t%s\t%s\t%.6f\t%.6f\t%.6f", key,
				info.kind or "?", height, data.foot or 0, unit))
			local states = {}
			for state in pairs(data.states) do
				if not only_states or only_states[state] then
					states[#states + 1] = state
				end
			end
			table.sort(states)
			for _, state in ipairs(states) do
				local names = data.states[state]
				local clip_name = names and names[1]
				if clip_name then
					dump_state(data, state, clip_name, unit)
				end
			end
		end
	end
end
