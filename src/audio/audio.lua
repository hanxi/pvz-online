-- 音频：sounds.dl 路径相对工程根，music/sfx 两个 group。
--
-- 接入口径：
--   * 菜单 / 选关共用 menu 曲，战斗按场景选曲（battle_music），切场景先停旧曲；
--   * 音量与静音落 save.json（music_volume / sfx_volume / muted），设置页实时生效；
--   * bus 音量是 miniaudio 的组增益，不会覆盖单条音效自己的默认音量。
local soluna = require "soluna"
local Save = require "src.save"
local assets = require "src.boot.assets"

local M = {
	ready = false,
	volumes = { music = 1.0, sfx = 1.0 },
	muted = false,
	track = nil,   -- 当前 BGM 的名字（重复调用不重开）
	voice = nil,   -- soluna.play_sound 返回的 voice
	buses = nil,
}

local function clamp(v)
	v = tonumber(v) or 0
	if v < 0 then
		return 0
	elseif v > 1 then
		return 1
	end
	return v
end

local function saved(key, default)
	return clamp(Save.get(key, default))
end

local function bus_volume(kind)
	return M.muted and 0 or M.volumes[kind]
end

-- 懒取 bus：audio_bus 在 load_sounds 之后才存在，失败也不能让游戏起不来。
-- 逐个缓存、只记成功的：整份音频包晚到时 bus 建不出来，如果这时把空表缓存住，
-- 后面 try_load 重试成功后 apply_bus_volume 也拿不到 bus，音量/静音全部失效。
local function open_buses()
	M.buses = M.buses or {}
	if not M.buses.music then
		local ok, music = pcall(soluna.audio_bus, "music")
		M.buses.music = ok and music or nil
	end
	if not M.buses.sfx then
		local ok, sfx = pcall(soluna.audio_bus, "sfx")
		M.buses.sfx = ok and sfx or nil
	end
	return M.buses
end

local function apply_bus_volume()
	local buses = open_buses()
	if buses.music and buses.music.set_volume then
		pcall(buses.music.set_volume, buses.music, bus_volume "music")
	end
	if buses.sfx and buses.sfx.set_volume then
		pcall(buses.sfx.set_volume, buses.sfx, bus_volume "sfx")
	end
end
M.apply = apply_bus_volume

-- 音频服务对同一 filename 的 init 是幂等的（bundles[filename] 命中直接返回），
-- 失败也不留半状态，所以可以由 tick 反复调用。没有它的话，整份 sounds.dl 晚到
-- （Web 后台层）就只有刷新页面一条路，且 bus 也没建出来，连音效都静音。
local function try_load()
	local ok, err = pcall(soluna.load_sounds, "build/audio/sounds.dl")
	if not ok then
		M.load_err = err
		return false
	end
	M.ready = true
	M.load_err = nil
	apply_bus_volume()
	return true
end

function M.init()
	M.volumes.music = saved("music_volume", 1.0)
	M.volumes.sfx = saved("sfx_volume", 1.0)
	local mute = Save.get("muted", false)
	M.muted = (mute == true or mute == 1)

	if try_load() then
		return true
	end
	print "warning: build/audio/sounds.dl not loaded (run: make assets)"
	print("[AUDIO] 音频包暂不可用（文件未到本地或解码失败："
		.. tostring(M.load_err) .. "），稍后重试")
	M.load_wait = 0
	M.load_retry_t = 0
	return false
end

function M.play(name, opts)
	if not M.ready or not name then
		return
	end
	return pcall(soluna.play_sound, name, opts)
end

local function stop_voice(fade)
	local voice = M.voice
	M.voice = nil
	M.track = nil
	if voice and voice.stop then
		pcall(voice.stop, voice, fade or 0)
	end
end

function M.stop_music(fade)
	M.want = nil
	M.retries = 0
	M.retry_wait = 0
	stop_voice(fade)
end

-- Web 边玩边下：BGM（十几 MB）不在「进场景要等的文件集」里，曲子可能比场景晚到。
-- 这里记住「想要的曲子」，由 App 的帧任务隔几秒重试，文件到了自动接上；
-- 选曲后才请求 BGM，重试按时间窗计，让弱网上较大的曲子有时间下完。
local RETRY_INTERVAL = 2		-- 单曲未接上：试播间隔（秒）
local RETRY_WINDOW = 600		-- 一次「要这首曲子」最多等多久（秒）
local LOAD_RETRY_INTERVAL = 5	-- 整份 sounds.dl 未就绪：重试 load_sounds 的间隔（秒）

local function start_track()
	local ok, voice, err = pcall(soluna.play_sound, M.want, { loop = true, group = "music" })
	if ok and voice then
		M.voice = voice
		M.track = M.want
		M.retries = 0
		M.retry_wait = 0
		return true
	end
	-- pcall 抛异常时错误在第二个返回值里；这里只提示一次，避免重试期间刷屏。
	-- 曲子晚到是正常的（Web 把 BGM 放后台层），引擎只会给出 "Unknown error" 这种
	-- 泛化描述，所以文案要说明「还会重试」，别让人误以为是硬失败。
	err = err or (not ok and voice) or "unknown error"
	M.last_err = err
	if M.warned_want ~= M.want then
		M.warned_want = M.want
		print("[AUDIO] BGM 暂不可用 " .. tostring(M.want) .. "（文件未到本地或解码失败："
			.. tostring(err) .. "），稍后重试")
	end
	return false
end

-- 播 BGM：同一首正在播就不重开；切曲先淡出旧曲，避免两首叠在一起。
function M.music(name)
	if not name then
		return
	end
	if soluna.platform == "wasm" then
		assets.request({ "assets/audio/bgm/" .. name .. ".ogg" })
	end
	if M.want ~= name then
		M.retries = 0
		M.retry_wait = 0
		M.warned_want = nil
		M.gave_up_want = nil
	elseif M.gave_up_want == name then
		-- 玩家又主动要这首（切回菜单等）：给一轮新窗口，文件可能刚好到了。
		-- 只有显式调用 music 才重置，帧循环不会反复续期。
		M.retries = 0
		M.retry_wait = 0
		M.gave_up_want = nil
	end
	M.want = name
	M.retry_t = 0
	-- 音频包还没到：先记下想要的曲子，tick 把包接上后从这里自动开始
	if not M.ready then
		if M.gave_up_load then
			-- 切场景再给一轮窗口，别因为菜单里停太久就整局静音
			M.gave_up_load = nil
			M.load_wait = 0
			M.load_retry_t = 0
		end
		return
	end
	if M.track == name and M.voice then
		local ok, playing = pcall(M.voice.playing, M.voice)
		if not ok or playing then
			return
		end
	end
	stop_voice(0.25)
	start_track()
end

-- 帧任务调用：音频包 / 目标曲子还没接上就隔几秒再试一次
function M.tick(dt)
	dt = dt or 0
	if not M.ready then
		-- 整份 sounds.dl 也走同一条重试路：先等文件，接上后立刻播想要的曲子
		if (M.load_wait or 0) >= RETRY_WINDOW then
			if not M.gave_up_load then
				M.gave_up_load = true
				print("[AUDIO] 音频包放弃重试：" .. tostring(M.load_err or "unknown error"))
			end
			return
		end
		M.load_wait = (M.load_wait or 0) + dt
		M.load_retry_t = (M.load_retry_t or 0) + dt
		if M.load_retry_t < LOAD_RETRY_INTERVAL then
			return
		end
		M.load_retry_t = 0
		if try_load() then
			print("[AUDIO] 音频包已到，重试成功")
			if M.want then
				start_track()
			end
		end
		return
	end
	if not M.want or M.track == M.want then
		return
	end
	if (M.retry_wait or 0) >= RETRY_WINDOW then
		if M.gave_up_want ~= M.want then
			M.gave_up_want = M.want
			print("[AUDIO] BGM 放弃重试 " .. tostring(M.want) .. "：" .. tostring(M.last_err or "unknown error"))
		end
		return
	end
	M.retry_t = (M.retry_t or 0) + dt
	if M.retry_t < RETRY_INTERVAL then
		return
	end
	M.retry_t = 0
	M.retries = (M.retries or 0) + 1
	M.retry_wait = (M.retry_wait or 0) + RETRY_INTERVAL
	start_track()
end

-- 场景 → BGM。客户端只有这些曲子；海滩/河流用 fog，中段地图用 garden。
local SCENE_BGM = {
	Day = "day",
	Day_6 = "day",
	IZDay = "day",
	Night = "night",
	Night_6 = "night",
	NightRoof = "roof",
	Pool = "pool",
	BigPool = "pool",
	ReversalPool = "pool",
	NightPool = "pool",
	RoofPool_night = "pool",
	Roof = "roof",
	Travel_roof = "roof",
	Travel_roof_dusk = "roof",
	Travel_roof_night = "roof",
	NormalBeach = "fog",
	TreasureBeach = "fog",
	LavaBeach = "fog",
	River = "fog",
	MidMap = "garden",
}

function M.battle_music(scene_key)
	M.music(SCENE_BGM[scene_key] or "day")
end

function M.set_volume(kind, value)
	if kind ~= "music" and kind ~= "sfx" then
		return
	end
	M.volumes[kind] = clamp(value)
	Save.set(kind == "music" and "music_volume" or "sfx_volume", M.volumes[kind])
	apply_bus_volume()
	return M.volumes[kind]
end

function M.get_volume(kind)
	return M.volumes[kind] or 0
end

function M.set_muted(on)
	M.muted = on and true or false
	Save.set("muted", M.muted)
	apply_bus_volume()
	return M.muted
end

function M.is_muted()
	return M.muted
end

return M
