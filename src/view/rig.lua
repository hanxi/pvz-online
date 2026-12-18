-- 骨骼播放器：数据来自 gen/rigs/tier_<包>.lua（构建期从 APK AnimationClip 导出，
-- 按流式包聚合；离线工具用逐实体的 gen/rigs/<Key>.lua）。
--
-- 与客户端（Unity）一致的语义：
--   * 部件树：parts 里每个节点有 parent 索引、局部位置/缩放；世界变换沿父链累积
--   * 根节点（parts[1]）是锚点：位置/旋转忽略，只取缩放（root motion 客户端不跟随）
--   * 循环状态按 clip 长度取模，一次性状态播完停末帧
--   * 状态切换时，上一个状态动画过的属性回到 prefab 默认值
--   * pivot 是归一化坐标（左下原点），绘制偏移 = (-px*w, -(1-py)*h)
--
-- soluna 的变换只有「单标量缩放 + 旋转 + 平移」，非均匀缩放取 (sx+sy)/2；
-- 镜像（僵尸掉头）走 extlua 外部材质 perspective_quad（见 src/material/perspective_quad.lua）。
local rigs = require "gen.rigs"
local assets = require "src.boot.assets"
local sprites = require "src.view.sprites"
local pq_stream = require "src.view.pq_stream"

-- 镜像材质由 main.game 的 extlua_preload 预载；缺失时（没编 sample 模块）镜像自动退化为不翻转。
local has_pq, pqmat = pcall(require, "ext.material.perspective_quad")
if not has_pq then
        pqmat = nil
end
-- 外部材质支持水平镜像、非均匀缩放和贴图亮度。几何变换保留图集的采样矩形。

local M = {}

local DEG = math.pi / 180
local BLEND_TIME = 0.15
local TRACE = os.getenv("PVZ_RIG_TRACE") ~= nil   -- 调试：部件世界坐标异常时打日志
local DUMP = os.getenv("PVZ_RIG_DUMP") ~= nil     -- 调试：逐部件打屏幕坐标（量大，短时用）
-- 调试：把骨骼时间冻结在指定秒数，方便和 tools/anim_review.py 渲染的同一相位逐像素对比。
-- PVZ_RIG_FREEZE=1.2 冻结在 1.2s；PVZ_RIG_FREEZE_FILE=/tmp/phase 则每帧读文件里的秒数，
-- 可以不起进程地扫相位（写一个数 → 截一张图）。两个都不设时正常播放。
local FREEZE = tonumber(os.getenv("PVZ_RIG_FREEZE") or "")
local FREEZE_FILE = os.getenv("PVZ_RIG_FREEZE_FILE")

local function freeze_time()
	if FREEZE_FILE then
		local f = io.open(FREEZE_FILE, "r")
		if f then
			local v = tonumber(f:read("*a") or "")
			f:close()
			return v
		end
		return nil
	end
	return FREEZE
end
local function lerp(a, b, u)
	return a + (b - a) * u
end

-- 缩放量化到 1%，用作 stream 缓存的 key（动画曲线逐帧变化，不量化会爆缓存）
local function quant_scale(v)
	local q = math.floor(math.abs(v) * 100 + 0.5)
	return q > 0 and q or 1
end

-- Unity 里父节点 m_IsActive=false 会隐藏整个子树，这里沿父链检查；
-- hidden 是运行时按部件下标隐藏（掉臂），与动画 active 通道独立，同样沿父链生效。
local function active_chain(parts, act, hidden, i)
	if act[i] == false or hidden and hidden[i] then
		return false
	end
	local parent = parts[i].parent
	if parent and parent > 0 and parent ~= i then
		return active_chain(parts, act, hidden, parent)
	end
	return true
end

-- 角度插值走最短路径（避免 170° → -170° 绕一圈）
local function lerp_angle(a, b, u)
	local d = (b - a) % (2 * math.pi)
	if d > math.pi then
		d = d - 2 * math.pi
	end
	return a + d * u
end

local function ensure_bundle(key)
	-- 部件贴图在 build/atlas/battle_XX.dl 里（名字固定 p<sid>）。具体哪几个包由
	-- gen/data/stream.lua 的 entities[key].bundles 给出：共享部件可能把同一个实体
	-- 拆到更早的包里，所以要把列到的包全部就绪才算可画。
	-- 未载入时返回 nil，由调用方下一帧重试（不要缓存失败，否则会把骨架废掉）。
	local ok, stream = pcall(require, "gen.data.stream")
	local info = (ok and type(stream) == "table") and stream.entities and stream.entities[key]
	local names = (info and info.bundles) or { "battle" }
	for _, name in ipairs(names) do
		if not sprites.bundle(name) then
			return nil
		end
	end
	return true
end

local tier_cache = {}   -- ["gen.rigs.tier_battle_00"] = 整层骨架表

local function load_data(key)
	local info = rigs[key]
	if not info then
		return nil
	end
	-- 骨架按流式包聚合成 gen/rigs/tier_<包>.lua：一个包 require 一次，
	-- 别退回逐实体文件（那会把站点请求数从 40 个拉到 600+）。
	if info.tier then
		local cached = tier_cache[info.tier]
		-- 弱网下页图可能先到，骨架聚合表晚到时保留下一次加载的机会。
		if cached == nil and (not assets.enabled or assets.ready(info.tier:gsub("%.", "/") .. ".lua")) then
			local ok, data = pcall(require, info.tier)
			cached = (ok and type(data) == "table") and data or false
			tier_cache[info.tier] = cached
		end
		if cached then
			return cached[key]
		end
	end
	-- 兼容旧索引（只有 lua 字段）
	if info.lua then
		local ok, data = pcall(require, info.lua)
		if ok and type(data) == "table" then
			return data
		end
	end
	return nil
end

-- 把 clips 从「通道 → 关键帧」转成「部件 → 通道 → 关键帧」，采样时按部件直接取。
local function prepare_clips(data)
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
				by_part[i] = {
					pos = ch, rot = rot, scale = scl,
					active = act, sprite = spr, sort = srt,
				}
			end
		end
		clip.by_part = by_part
	end
end

-- 关键帧数组是扁平行：{t, a, b, ...}。二分后线性插值。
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

-- 阶跃采样（显隐 / 换图 / 排序）：取最后一个 t <= 采样时刻的关键帧。
local function sample_step(keys, t)
	local n = #keys
	if n == 0 then
		return nil
	end
	if t < keys[1][1] then
		-- Unity 的 ObjectReference/bool 曲线在首键之前 clamp 到首键值。
		-- attack 的 outerarm_hand 首键 t=1.33 才切小图（24×30），若首键前用
		-- prefab 大图（104×113）搭配 scale 3.978 会变 4 倍巨手，与实机不符。
		return keys[1]
	end
	if t == keys[1][1] then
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
	return keys[lo]
end

local Rig = {}
Rig.__index = Rig
M.Rig = Rig

function M.available(key)
	return rigs[key] ~= nil and load_data(key) ~= nil
end

function M.new(key, opts)
	local bundle = rigs[key] and ensure_bundle(key)
	if not bundle then
		return nil
	end
	local data = load_data(key)
	if not data then
		return nil
	end
	if not data.prepared then
		prepare_clips(data)
		data.prepared = true
	end
	-- 构造期把 sid 解析成全局 sprite id，绘制循环里不再拼 "p"..sid
	if not data.sids then
		data.sids = {}
		for sid in pairs(data.sprites or {}) do
			data.sids[sid] = sprites.get("p" .. sid)
		end
	end
	local self = setmetatable({}, Rig)
	self.key = key
	self.data = data
	self.ids = data.sids
	self.bundle = bundle
	-- 默认 1 单位 = 90px；调用方按实体目标高度覆盖
	self.unit = (opts and opts.unit) or 90
	self.scale = (opts and opts.scale) or 1

	-- 绘制顺序：按 sortingOrder 升序；同序保持 parts 顺序（稳定）
	self.draw_order = {}
	for i = 1, #data.parts do
		self.draw_order[i] = i
	end
	table.sort(self.draw_order, function(a, b)
		local oa, ob = data.parts[a].order, data.parts[b].order
		if oa == ob then
			return a < b
		end
		return oa < ob
	end)

	self.pos = {}
	self.rot = {}
	self.scale_c = {}
	self.active = {}
	self.sprite = {}
	self.sort = {}
	self.world_cache = {}

	self.state = nil
	self.time = 0
	self.once = false
	self:reset_pose()
	return self
end

function Rig:has_state(name)
	local clips = self.data.states[name]
	return clips ~= nil and #clips > 0
end

function Rig:reset_pose()
	self.pos = {}
	self.rot = {}
	self.scale_c = {}
	for i = 1, #self.data.parts do
		local p = self.data.parts[i]
		self.active[i] = p.active
		self.sprite[i] = p.sprite
		self.sort[i] = p.order
	end
	self.world_cache = {}
end

function Rig:play(state, once)
	if not self:has_state(state) then
		-- 目标状态不存在时回退到 idle，且必须一并清掉 once：
		-- 向日葵没有 shoot 状态，逻辑层产阳光时会 play("shoot", true)，
		-- 回退到 idle 后若沿用 once，idle 播完就停在末帧（植物再也不动）。
		state = "idle"
		if not self:has_state(state) then
			state = nil
		end
		once = false
	end
	if state == self.state then
		if once ~= nil then
			self.once = once
		end
		return
	end
	self.state = state
	self.time = 0
	-- 记录切换前的姿态，下一帧起在 BLEND_TIME 内过渡到新状态首帧
	-- active 要深拷快照：reset_pose 是原地改写 self.active，直接引用会被覆盖
	local old_active = {}
	for i = 1, #self.active do
		old_active[i] = self.active[i]
	end
	self.blend_from = { pos = self.pos, rot = self.rot, scale = self.scale_c, active = old_active }
	self.blend_t = 0
	self.once = once or false
	self:reset_pose()
end

function Rig:clip_length()
	local state = self.state
	local names = state and self.data.states[state]
	local clip = names and self.data.clips[names[1]]
	return clip and clip.len or 0
end

function Rig:update(dt)
	if not self.state then
		return
	end
	local names = self.data.states[self.state]
	local clip = names and self.data.clips[names[1]]
	if not clip then
		return
	end
	local len = clip.len or 0
	local frozen = freeze_time()
	if frozen then
		-- 冻结：只用来复现实机同相位截图，不参与正常播放
		self.time = len > 0 and (frozen % len) or frozen
		self.blend_from = nil
	else
		self.time = self.time + dt
		if len > 0 then
			if self.once then
				if self.time > len then
					self.time = len
				end
			else
				self.time = self.time % len
			end
		end
	end
	self:apply(clip, self.time)
	if self.blend_from then
		self.blend_t = self.blend_t + dt
		local u = self.blend_t / BLEND_TIME
		if u >= 1 then
			self.blend_from = nil
		else
			self:blend_pose(self.blend_from, u)
			self.world_cache = {}
		end
	end
end

-- 把当前（新状态）姿态与切换前姿态按 u 混合
function Rig:blend_pose(from, u)
	local parts = self.data.parts
	for i = 2, #parts do
		local p = parts[i]
		local fp, tp = from.pos[i], self.pos[i]
		local fx = fp and fp[1] or p.pos[1]
		local fy = fp and fp[2] or p.pos[2]
		local tx = tp and tp[1] or p.pos[1]
		local ty = tp and tp[2] or p.pos[2]
		self.pos[i] = { lerp(fx, tx, u), lerp(fy, ty, u) }
		self.rot[i] = lerp_angle(from.rot[i] or 0, self.rot[i] or 0, u)
		local fs, ts = from.scale[i], self.scale_c[i]
		local fsx = fs and fs[1] or p.scale[1]
		local fsy = fs and fs[2] or p.scale[2]
		local tsx = ts and ts[1] or p.scale[1]
		local tsy = ts and ts[2] or p.scale[2]
		self.scale_c[i] = { lerp(fsx, tsx, u), lerp(fsy, tsy, u) }
	end
end

function Rig:apply(clip, t)
	-- 先回默认值，再按本 clip 的通道覆盖（= Unity 状态切换语义）
	self:reset_pose()
	local by_part = clip.by_part
	if not by_part then
		return
	end
	for i, ch in pairs(by_part) do
		if ch.pos then
			local v = sample_lerp(ch.pos, t, 2)
			if v then
				self.pos[i] = { v[2], v[3] }
			end
		end
		if ch.rot then
			local v = sample_lerp(ch.rot, t, 1)
			if v then
				self.rot[i] = v[2] * DEG
			end
		end
		if ch.scale then
			local v = sample_lerp(ch.scale, t, 2)
			if v then
				self.scale_c[i] = { v[2], v[3] }
			end
		end
		if ch.active then
			local v = sample_step(ch.active, t)
			if v then
				self.active[i] = v[2] >= 0.5
			end
		end
		if ch.sprite then
			local v = sample_step(ch.sprite, t)
			if v and v[2] > 0 then
				self.sprite[i] = v[2]
			end
		end
		if ch.sort then
			local v = sample_step(ch.sort, t)
			if v then
				self.sort[i] = v[2]
			end
		end
	end
	-- sorting 曲线会改绘制顺序，重排一次
	local parts = self.data.parts
	local dirty = false
	for i = 1, #parts do
		if self.sort[i] ~= parts[i].order then
			dirty = true
			break
		end
	end
	if dirty then
		table.sort(self.draw_order, function(a, b)
			if self.sort[a] == self.sort[b] then
				return a < b
			end
			return self.sort[a] < self.sort[b]
		end)
	end
end

-- 世界变换（记忆化递归）：Unity 语义 x/y 向上，rotation 正为逆时针。
function Rig:world(i)
	local cached = self.world_cache[i]
	if cached then
		return cached
	end
	local parts = self.data.parts
	local p = parts[i]
	local parent = p.parent
	local bx, by, brot, bsx, bsy = 0, 0, 0, 1, 1
	if parent and parent > 0 then
		local bw = self:world(parent)
		bx, by, brot, bsx, bsy = bw[1], bw[2], bw[3], bw[4], bw[5]
	end
	local lx, ly = p.pos[1], p.pos[2]
	if i == 1 then
		lx, ly = 0, 0            -- 根节点是锚点
	elseif self.pos[i] then
		lx, ly = self.pos[i][1], self.pos[i][2]
	end
	local lrot = i == 1 and 0 or (self.rot[i] or 0)
	local sc = self.scale_c[i]
	local lsx = sc and sc[1] or p.scale[1]
	local lsy = sc and sc[2] or p.scale[2]
	local c, s = math.cos(brot), math.sin(brot)
	local wx = bx + c * lx * bsx - s * ly * bsy
	local wy = by + s * lx * bsx + c * ly * bsy
	local w = { wx, wy, brot + lrot, bsx * lsx, bsy * lsy }
	self.world_cache[i] = w
	return w
end

-- (x, y) 落在指定挂点或默认脚底。flip 为真时整个骨骼水平镜像。
function Rig:draw(batch, x, y, scale, flip, anchor)
	if not self.bundle then
		return
	end
	if flip == nil then
		flip = self.flip
	end
	if flip and not pqmat then
		flip = false   -- 镜像材质不可用：宁可朝向不对，也不静默画错位置
	end
	local brightness = pqmat and pqmat.supports_brightness and self.brightness or nil
	local u = self.unit * (scale or self.scale)
	local parts = self.data.parts
	-- 根原点相对脚底的偏移：foot 是最低点相对根原点的 Unity y（向上为正）
	local ox = x
	local oy = y + (self.data.foot or 0) * u
	if anchor then
		local point = self:world(anchor)
		ox = x - point[1] * u * (flip and -1 or 1)
		oy = y + point[2] * u
	end
	local origin_screen_y = oy
	-- 显隐不参与插值：按 Unity crossfade 语义，过渡过半前仍用旧状态的显隐，
	-- 过半后才切新状态。否则 walk→die 时 head/jaw/hair 在身体还站着时瞬间消失，
	-- 会出现约 0.15s 的“站立无头僵尸”。
	local act = self.active
	if self.blend_from and self.blend_from.active and self.blend_t < BLEND_TIME * 0.5 then
		act = self.blend_from.active
	end
	local drawn = 0
	for k = 1, #self.draw_order do
		local i = self.draw_order[k]
		local p = parts[i]
		local sid = self.sprite[i]
		if self.sprite_overrides then
			sid = self.sprite_overrides[sid] or sid
		end
		if sid and sid > 0 and p.w > 0 and active_chain(parts, act, self.hidden_parts, i) then
			local sprite_id = self.ids[sid]
			if sprite_id then
				drawn = drawn + 1
				-- 换图后尺寸/pivot 可能不同（如断手小图），以 sprite 元数据为准；
				-- f 是「贴图像素 → 屏幕尺寸」的放大倍数（构建期按屏占比裁的分辨率）
				local meta = self.data.sprites and self.data.sprites[sid]
				local sw, sh, spx, spy, f = p.w, p.h, p.px, p.py, 1
				if meta then
					sw, sh, spx, spy, f = meta[1], meta[2], meta[3], meta[4], meta[5] or 1
				end
				local w = self:world(i)
				local sx, sy = w[4], w[5]
				local ax, ay = math.abs(sx), math.abs(sy)
				-- 核心 batch 只有单标量缩放：均匀部件用平均值，非均匀（茎等）走 extlua 材质
				local s = (ax + ay) * 0.5
				-- layer 的缩放作用在「sprite 原始像素」上：Sprite PPU=100
				local layer_s = s * u / 100 * f
				if layer_s > 0.0001 then
					-- 镜像：部件 x 以根轴线取反，旋转取反；pivot 落在镜像后 sprite 的对应侧
					local px = flip and (ox - w[1] * u) or (ox + w[1] * u)
					local py = origin_screen_y - w[2] * u
					-- sprite 最终中心 = 部件原点 + pivot 偏移经 layer 缩放/旋转后的位移
					local offx, offy
					if flip then
						offx, offy = (1 - spx) * sw, -(1 - spy) * sh
					else
						offx, offy = -spx * sw, -(1 - spy) * sh
					end
					local r = flip and w[3] or -w[3]
					local cosr, sinr = math.cos(r), math.sin(r)
					local fcx = px + (cosr * offx - sinr * offy) * layer_s
					local fcy = py + (sinr * offx + cosr * offy) * layer_s
					if TRACE and (math.abs(fcx - x) > 130 or fcy < y - 260 or fcy > y + 40
						or math.abs(w[1]) > 1.5 or w[2] < -0.6 or w[2] > 4.2) then
						print(string.format(
							"[RIGTRACE] %s part=%s sid=%d sw=%.0f sh=%.0f piv=%.2f,%.2f px=%.0f py=%.0f fcx=%.0f fcy=%.0f x=%.0f y=%.0f t=%.3f state=%s",
							tostring(self.key), p.name, sid, sw, sh, spx, spy, px, py, fcx, fcy, x, y,
							self.time or -1, tostring(self.state)))
					end
					if DUMP then
						print(string.format("[RIGDUMP] %s %s px=%.2f py=%.2f sw=%.2f sh=%.2f r=%.4f ls=%.4f offx=%.2f offy=%.2f ax=%.3f ay=%.3f x=%.0f t=%.3f",
								tostring(self.key), p.name, px, py, sw, sh, r, layer_s, offx, offy, ax, ay, x, self.time or -1))
					end
					-- 发亮使用同一套材质。均匀部件的缩放保留在 layer，亮度变化时位置不动。
					local nonuniform = math.abs(ax - ay) > 0.02 * math.max(ax, ay)
					local reshape = flip or nonuniform
					if pqmat and (reshape or brightness) then
						local draw_scale, sx, sy = layer_s, 1, 1
						if reshape then
							draw_scale, sx, sy = u / 100, ax * f, ay * f
						end
						-- stream 缓存与失效统一在 pq_stream（换关重排末页会改 uv，必须重建）
						local stream = pq_stream.sprite(sprite_id, {
							sin_angle = 0,
							cos_angle = flip and -1 or 1,
							scale_x = quant_scale(sx) / 100,
							scale_y = quant_scale(sy) / 100,
							brightness = brightness,
						})
						if stream then
							batch:layer(draw_scale, r, px, py)
							batch:add(stream, offx * sx, offy * sy)
							batch:layer()
						elseif not flip then
							-- 材质创建失败（宿主单测/未编 pvzmat）：非均匀部件退核心批处理，
							-- 宁可缩放不均也不丢部件；镜像无法用核心批处理表达，只能跳过。
							batch:layer(layer_s, r, px, py)
							batch:add(sprite_id, offx, offy)
							batch:layer()
						end
					else
						-- Unity 逆时针为正，sokol 屏幕 y 向下 → 取反（已在 r 里处理）
						batch:layer(layer_s, r, px, py)
						batch:add(sprite_id, offx, offy)
						batch:layer()
					end
				end
			end
		end
	end
	if TRACE and drawn < 4 then
		print(string.format("[RIGTRACE] FEWPARTS %s state=%s drawn=%d t=%.3f blend=%.3f x=%.1f y=%.1f",
			tostring(self.key), tostring(self.state), drawn, self.time or -1,
			self.blend_from and (self.blend_t or 0) or -1, x, y))
	end
end

function Rig:content_height_px(scale)
	return (self.data.height or 1) * self.unit * (scale or self.scale)
end

return M
