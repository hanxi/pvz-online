-- 音频：sounds.dl 路径相对工程根，music/sfx 两个 group。
--
-- 接入口径：
--   * 菜单 / 选关共用 menu 曲，战斗按场景选曲（battle_music），切场景先停旧曲；
--   * 音量与静音落 save.json（music_volume / sfx_volume / muted），设置页实时生效；
--   * bus 音量是 miniaudio 的组增益，不会覆盖单条音效自己的默认音量。
local soluna = require "soluna"
local Save = require "src.save"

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

-- 懒取 bus：audio_bus 在 load_sounds 之后才存在，失败也不能让游戏起不来
local function open_buses()
	if M.buses then
		return M.buses
	end
	local ok_music, music = pcall(soluna.audio_bus, "music")
	local ok_sfx, sfx = pcall(soluna.audio_bus, "sfx")
	M.buses = {
		music = (ok_music and music) or nil,
		sfx = (ok_sfx and sfx) or nil,
	}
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

function M.init()
	M.volumes.music = saved("music_volume", 1.0)
	M.volumes.sfx = saved("sfx_volume", 1.0)
	local mute = Save.get("muted", false)
	M.muted = (mute == true or mute == 1)

	local ok, err = pcall(soluna.load_sounds, "build/audio/sounds.dl")
	M.ready = ok
	if not ok then
		print "warning: build/audio/sounds.dl not loaded (run: make assets)"
		print("[AUDIO] " .. tostring(err))
		return false
	end
	apply_bus_volume()
	return true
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
	if not M.ready then
		return
	end
	M.want = nil
	M.retries = 0
	stop_voice(fade)
end

-- Web 边玩边下：BGM（十几 MB）不在「进场景要等的文件集」里，曲子可能比场景晚到。
-- 这里记住「想要的曲子」，由 App 的帧任务隔几秒重试，文件到了自动接上；
-- 重试有上限，真的是写错的曲名也不会刷屏。
local RETRY_INTERVAL = 2
local RETRY_MAX = 30

local function start_track()
	local ok, voice, err = pcall(soluna.play_sound, M.want, { loop = true, group = "music" })
	if ok and voice then
		M.voice = voice
		M.track = M.want
		M.retries = 0
		return true
	end
	if M.warned_want ~= M.want then
		M.warned_want = M.want
		print("[AUDIO] music 失败 " .. tostring(M.want) .. ": " .. tostring(err))
	end
	return false
end

-- 播 BGM：同一首正在播就不重开；切曲先淡出旧曲，避免两首叠在一起。
function M.music(name)
	if not M.ready or not name then
		return
	end
	if M.want ~= name then
		M.retries = 0
		M.warned_want = nil
	end
	M.want = name
	M.retry_t = 0
	if M.track == name and M.voice then
		local ok, playing = pcall(M.voice.playing, M.voice)
		if not ok or playing then
			return
		end
	end
	stop_voice(0.25)
	start_track()
end

-- 帧任务调用：目标曲子还没接上就隔 RETRY_INTERVAL 再试一次
function M.tick(dt)
	if not M.ready or not M.want or M.track == M.want then
		return
	end
	if (M.retries or 0) >= RETRY_MAX then
		return
	end
	M.retry_t = (M.retry_t or 0) + (dt or 0)
	if M.retry_t < RETRY_INTERVAL then
		return
	end
	M.retry_t = 0
	M.retries = (M.retries or 0) + 1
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
