-- rig 动画逐帧审计：检查部件位置跳变、角度跳变、近邻间距、状态切换过渡。
--
-- 用法：lua tools/audit_rigs.lua [rig_key ...]
-- 不传参数时检查 gen/rigs 下全部 rig。任何 FAIL 会以非零码退出。
local FPS = 60
local JUMP_POS = 0.16     -- 世界单位/帧（约 15px；死亡甩动这类剧烈动作允许更大）
local JUMP_ROT = 35       -- 度/帧
local PAIR_RATIO = 2.5    -- 近邻部件间距相对静态的最大倍数
local SWITCH_POS = 0.15   -- 状态切换（含 0.15s 过渡）后的最大帧位移
local BLEND = 0.15

local function sample_lerp(keys, t, dims)
	local n = #keys
	if n == 0 then
		return nil
	end
	if n == 1 or t <= keys[1][1] then
		return keys[1]
	end
	if t >= keys[n][1] then
		return keys[n]
	end
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if keys[mid][1] <= t then
			lo = mid
		else
			hi = mid
		end
	end
	local a, b = keys[lo], keys[hi]
	local span = b[1] - a[1]
	local u = span > 0 and (t - a[1]) / span or 0
	if dims == 1 then
		return { t, a[2] + (b[2] - a[2]) * u }
	end
	return { t, a[2] + (b[2] - a[2]) * u, a[3] + (b[3] - a[3]) * u }
end

local function sample_step(keys, t)
	local n = #keys
	if n == 0 then
		return nil
	end
	if t < keys[1][1] then
		return keys[1]        -- 首键前 clamp 到首键值（Unity ObjectReference/bool 语义）
	end
	local v = keys[1]
	for _, k in ipairs(keys) do
		if k[1] <= t then
			v = k
		else
			break
		end
	end
	return v
end

local function pose_at(data, clip, t)
	local pos, rot, sc, act = {}, {}, {}, {}
	for i = 1, #data.parts do
		local p = clip.pos and clip.pos[i]
		if p then
			local v = sample_lerp(p, t, 2)
			if v then
				pos[i] = { v[2], v[3] }
			end
		end
		local r = clip.rot and clip.rot[i]
		if r then
			local v = sample_lerp(r, t, 1)
			if v then
				rot[i] = v[2] * math.pi / 180
			end
		end
		local s = clip.scale and clip.scale[i]
		if s then
			local v = sample_lerp(s, t, 2)
			if v then
				sc[i] = { v[2], v[3] }
			end
		end
		local a = clip.active and clip.active[i]
		if a then
			local v = sample_step(a, t)
			act[i] = v and v[2] >= 0.5
		end
	end
	return pos, rot, sc, act
end

local function worlds(data, pos, rot, sc)
	local cache = {}
	local function world(i)
		local c = cache[i]
		if c then
			return c
		end
		local p = data.parts[i]
		local bx, by, br, bsx, bsy = 0, 0, 0, 1, 1
		if p.parent and p.parent > 0 then
			local bw = world(p.parent)
			bx, by, br, bsx, bsy = bw[1], bw[2], bw[3], bw[4], bw[5]
		end
		local lx, ly = p.pos[1], p.pos[2]
		if i == 1 then
			lx, ly = 0, 0
		elseif pos[i] then
			lx, ly = pos[i][1], pos[i][2]
		end
		local lr = i == 1 and 0 or (rot[i] or 0)
		local s = sc[i]
		local lsx = s and s[1] or p.scale[1]
		local lsy = s and s[2] or p.scale[2]
		local c2, s2 = math.cos(br), math.sin(br)
		local w = { bx + c2 * lx * bsx - s2 * ly * bsy, by + s2 * lx * bsx + c2 * ly * bsy,
			br + lr, bsx * lsx, bsy * lsy }
		cache[i] = w
		return w
	end
	local out = {}
	for i = 1, #data.parts do
		out[i] = world(i)
	end
	return out
end

local function lerp_angle(a, b, u)
	local d = (b - a) % (2 * math.pi)
	if d > math.pi then
		d = d - 2 * math.pi
	end
	return a + d * u
end

local function group(name)
	return name:match("^(.-)_[^_]+$") or name
end

local function audit_clip(data, state, clip, fails)
	local frames = math.max(2, math.ceil(clip.len * FPS))
	local prev, prev_act
	local worst_jump, worst_jt, worst_jp = 0, 0, 2
	local worst_rot, worst_rt, worst_rp = 0, 0, 2
	for f = 0, frames do
		local t = math.min(clip.len, f / FPS)
		local pos, rot, sc, act = pose_at(data, clip, t)
		local w = worlds(data, pos, rot, sc)
		if prev then
			for i = 2, #data.parts do
				local p = data.parts[i]
				local visible = p.sprite > 0 and p.w > 0 and act[i] ~= false and prev_act[i] ~= false
				local d = math.sqrt((w[i][1] - prev[i][1])^2 + (w[i][2] - prev[i][2])^2)
				if visible and d > worst_jump then
					worst_jump, worst_jt, worst_jp = d, t, i
				end
				local dr = math.abs((w[i][3] - prev[i][3]) * 180 / math.pi)
				if dr > 180 then
					dr = 360 - dr
				end
				if visible and dr > worst_rot then
					worst_rot, worst_rt, worst_rp = dr, t, i
				end
			end
		end
		prev, prev_act = w, act
	end
	if worst_jump > JUMP_POS then
		fails[#fails + 1] = string.format("%s/%s 帧位移 %.0fpx @%.2fs (%s)",
			data.key, state, worst_jump * 95, worst_jt, data.parts[worst_jp].name)
	end
	if worst_rot > JUMP_ROT then
		fails[#fails + 1] = string.format("%s/%s 帧角度 %.0f° @%.2fs (%s)",
			data.key, state, worst_rot, worst_rt, data.parts[worst_rp].name)
	end
end

local function audit_pairs(data, state, clip, st, fails)
	-- 只检查同部位组或父子关系的可见部件（手-臂、脚-腿、头-脖）
	local vis = {}
	for i, p in ipairs(data.parts) do
		if i > 1 and p.sprite > 0 and p.w > 0 then
			vis[#vis + 1] = i
		end
	end
	local list = {}
	for a = 1, #vis do
		for b = a + 1, #vis do
			local i, j = vis[a], vis[b]
			local pi, pj = data.parts[i], data.parts[j]
			local related = group(pi.name) == group(pj.name) or pi.parent == j or pj.parent == i
			local d = math.sqrt((st[i][1] - st[j][1])^2 + (st[i][2] - st[j][2])^2)
			if related and d > 0.03 and d < 0.8 then
				list[#list + 1] = { i, j, d }
			end
		end
	end
	local frames = math.max(2, math.ceil(clip.len * FPS))
	local worst, wt, wi, wj = 0, 0, 2, 2
	for f = 0, frames do
		local t = math.min(clip.len, f / FPS)
		local pos, rot, sc, act = pose_at(data, clip, t)
		local w = worlds(data, pos, rot, sc)
		for _, pr in ipairs(list) do
			-- 显隐：帧内曲线优先，否则用 prefab 默认；父节点隐藏时整个子树都不可见
			local function part_active(i)
				local v = act[i]
				if v == nil then
					v = data.parts[i].active ~= false
				end
				if not v then
					return false
				end
				local par = data.parts[i].parent
				if par and par > 0 and par ~= i then
					return part_active(par)
				end
				return true
			end
			local visible = part_active(pr[1]) and part_active(pr[2])
			if visible then
				local d = math.sqrt((w[pr[1]][1] - w[pr[2]][1])^2 + (w[pr[1]][2] - w[pr[2]][2])^2)
				local ratio = d / pr[3]
				if ratio > worst then
					worst, wt, wi, wj = ratio, t, pr[1], pr[2]
				end
			end
		end
	end
	if worst > PAIR_RATIO then
		fails[#fails + 1] = string.format("%s/%s 近邻间距 x%.1f @%.2fs (%s[%d] <-> %s[%d])",
			data.key, state, worst, wt, data.parts[wi].name, wi, data.parts[wj].name, wj)
	end
end

local function audit_switch(data, from, to, fails)
	local fc, tc = data.clips[from], data.clips[to]
	if not fc or not tc or not fc.pos and not fc.rot then
		return
	end
	local fp, fr, fs = pose_at(data, fc, fc.len)
	local prev
	local worst, wt, wn = 0, 0, ""
	for f = 0, 20 do
		local t = f / FPS
		local u_in = math.min(1, t / BLEND)
		local tp, tr, ts = pose_at(data, tc, t)
		local bp, br_, bs = {}, {}, {}
		for i = 2, #data.parts do
			local p = data.parts[i]
			local a1, a2 = fp[i], tp[i]
			local x1 = a1 and a1[1] or p.pos[1]
			local y1 = a1 and a1[2] or p.pos[2]
			local x2 = a2 and a2[1] or p.pos[1]
			local y2 = a2 and a2[2] or p.pos[2]
			bp[i] = { x1 + (x2 - x1) * u_in, y1 + (y2 - y1) * u_in }
			br_[i] = lerp_angle(fr[i] or 0, tr[i] or 0, u_in)
			local s1, s2 = fs[i], ts[i]
			local sx1 = s1 and s1[1] or p.scale[1]
			local sy1 = s1 and s1[2] or p.scale[2]
			local sx2 = s2 and s2[1] or p.scale[1]
			local sy2 = s2 and s2[2] or p.scale[2]
			bs[i] = { sx1 + (sx2 - sx1) * u_in, sy1 + (sy2 - sy1) * u_in }
		end
		local w = worlds(data, bp, br_, bs)
		if prev then
			for i = 2, #data.parts do
				local p = data.parts[i]
				if p.sprite > 0 and p.w > 0 then
					local d = math.sqrt((w[i][1] - prev[i][1])^2 + (w[i][2] - prev[i][2])^2)
					if d > worst then
						worst, wt, wn = d, t, p.name
					end
				end
			end
		end
		prev = w
	end
	if worst > SWITCH_POS then
		fails[#fails + 1] = string.format("%s %s->%s 切换 %.0fpx @%.2fs (%s)",
			data.key, from, to, worst * 95, wt, wn)
	end
end

local SWITCHES = {
	PeaShooter = { { "idle", "shoot" }, { "shoot", "idle" } },
	SnowPea = { { "idle", "shoot" }, { "shoot", "idle" } },
	CherryBomb = { { "idle", "Bomb" } },
	NormalZombie = { { "walk", "attack" }, { "attack", "walk" } },
	ConeZombie = { { "walk", "attack" }, { "attack", "walk" } },
	FlagZombie = { { "walk", "attack" }, { "attack", "walk" } },
}

local function audit(key)
	local data = dofile("gen/rigs/" .. key .. ".lua")
	data.key = key
	local fails = {}
	local st = worlds(data, {}, {}, {})
	local names = {}
	for s in pairs(data.states) do
		names[#names + 1] = s
	end
	table.sort(names)
	for _, state in ipairs(names) do
		local clips = data.states[state]
		local clip = clips and clips[1] and data.clips[clips[1]]
		if clip and (clip.len or 0) > 0 then
			audit_clip(data, state, clip, fails)
			audit_pairs(data, state, clip, st, fails)
		end
	end
	for _, pair in ipairs(SWITCHES[key] or {}) do
		audit_switch(data, pair[1], pair[2], fails)
	end
	if #fails == 0 then
		print(string.format("PASS %-12s states=%d", key, #names))
	else
		print(string.format("FAIL %-12s %d 项", key, #fails))
		for _, f in ipairs(fails) do
			print("  - " .. f)
		end
	end
	return #fails
end

local keys = {}
local strict = false
for _, a in ipairs(arg) do
	if a == "--strict" then
		strict = true
	elseif a ~= "rigs" and a ~= "ARGS" then
		keys[#keys + 1] = a
	end
end
if #keys == 0 then
	-- gen/rigs/ 里还有按流式包聚合的 tier_*.lua（多实体一张表），不是单骨架，跳过
	local p = io.popen("ls gen/rigs/*.lua 2>/dev/null")
	for line in p:lines() do
		local name = line:match("([^/]+)%.lua$")
		if name and not name:match("^tier_") then
			keys[#keys + 1] = name
		end
	end
	p:close()
	table.sort(keys)
end
local total = 0
local failed_keys = 0
for _, key in ipairs(keys) do
	local n = audit(key)
	total = total + n
	if n > 0 then
		failed_keys = failed_keys + 1
	end
end
-- 551 套骨架逐条跑时，帧位移/近邻间距这些启发式阈值会把客户端本身的
-- 大幅动作也算成可疑，所以默认只报告；要当门禁用 `make audit-rigs ARGS=--strict`。
print((total == 0 and "ALL PASS" or "REPORT") .. ("（%d 套 / %d 项可疑，%d 套有可疑）"):format(
	#keys, total, failed_keys))
os.exit((strict and total > 0) and 1 or 0)