-- 音频门禁：BGM 晚到时的重试（Web 边玩边下把音频放在后台层，曲子可能比场景晚）。
--
-- 背景：BGM 已移出首屏 boot（十几 MB），进场景时文件可能还没到，play_sound 会失败；
-- 极端情况下整份 sounds.dl 也没就绪。audio.music 记住「想要的曲子」，audio.tick
-- 每帧被 App 调一次：包没到就隔 5s 重试 load_sounds，曲没到就隔 2s 重试试播，
-- 到货后自动接上；时间窗（600s）满了才放弃，写错的曲名不会永远占用重试。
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

package.loaded["src.save"] = {
	get = function(_, default) return default end,
	set = function() end,
}

local load_calls, load_fails = 0, 1
local plays, play_fails = 0, 0
local voice = { playing = function() return true end, stop = function() end }
-- audio_bus 只有 load_sounds 成功后才会建出来（soluna 的 has_bus 看 group），
-- 用来重现「包晚到、bus 晚建」的时序
local BUS_READY = true
local buses = {}
package.loaded["soluna"] = {
	load_sounds = function()
		load_calls = load_calls + 1
		if load_fails > 0 then
			load_fails = load_fails - 1
			error "sounds.dl not ready"
		end
		return true
	end,
	audio_bus = function(name)
		if not BUS_READY then
			return nil, "Unknown audio bus " .. tostring(name)
		end
		local bus = buses[name]
		if not bus then
			bus = { volume = nil }
			bus.set_volume = function(self, v) self.volume = v end
			buses[name] = bus
		end
		return bus
	end,
	play_sound = function()
		plays = plays + 1
		if play_fails > 0 then
			play_fails = play_fails - 1
			return nil, "file not found"
		end
		return voice
	end,
}

local audio = require "src.audio.audio"

-- 一、整份音频包晚到：init 失败不阻断启动，tick 重试 load_sounds 成功后自动接上 BGM
check("包缺失时 init 返回 false 且不崩", audio.init() == false)
check("包缺失时不是 ready", audio.ready == false)
audio.music "day"
check("包缺失也记住想要的曲子", audio.want == "day" and audio.track == nil)
check("包缺失不试播", plays == 0, ("plays=%d"):format(plays))
audio.tick(4.9)
check("不到 5s 不重试 load_sounds", load_calls == 1, ("load_calls=%d"):format(load_calls))
audio.tick(0.2)
check("到 5s 重新 load_sounds", load_calls == 2, ("load_calls=%d"):format(load_calls))
check("包接上后自动播想要的曲子", audio.ready == true and audio.track == "day",
	("track=%s"):format(tostring(audio.track)))
check("接上只播一次", plays == 1, ("plays=%d"):format(plays))
audio.tick(10)
check("接上后不再 load / 不再播", load_calls == 2 and plays == 1)

-- 二、单曲晚到：切曲时文件还没到，隔 2s 重试，到货接上
play_fails = 2
audio.music "night"
check("切曲先尝试一次（失败静默）", plays == 2 and audio.track == nil)
audio.tick(1.0)
check("不到 2s 不重试", plays == 2, ("plays=%d"):format(plays))
audio.tick(1.1)
check("到 2s 重试一次", plays == 3, ("plays=%d"):format(plays))
audio.tick(2.0)
check("文件到货后接上", plays == 4 and audio.track == "night", ("plays=%d"):format(plays))
audio.tick(10)
check("接上后不再重试", plays == 4, ("plays=%d"):format(plays))

-- 三、一直没到：时间窗（600s）内按 2s 间隔重试，超窗才放弃
audio.stop_music(0)
check("stop_music 清掉目标", audio.want == nil and audio.track == nil)
play_fails = math.huge
audio.music "boss"
local before = plays
for _ = 1, 400 do
	audio.tick(2) -- 800s，远超窗口
end
check("窗口内按 2s 重试到 600s", plays - before == 300, ("%d 次"):format(plays - before))
check("超窗后记下放弃", audio.gave_up_want == "boss")
local stuck = plays
for _ = 1, 10 do
	audio.tick(2)
end
check("放弃后不再重试", plays == stuck, ("plays=%d"):format(plays - stuck))

-- 四、放弃后再显式要这首：给一轮新窗口并立即重试（文件可能刚好到）
play_fails = 0
audio.music "boss"
check("再次要曲重置窗口并接上", audio.track == "boss" and audio.retry_wait == 0)

-- 五、音频包一直没到：超窗放弃，但玩家再要曲时重开一轮
audio.stop_music(0)
audio.ready = false
audio.gave_up_load = nil
audio.load_wait = 0
audio.load_retry_t = 0
load_fails = math.huge
audio.music "day"
local loads = load_calls
for _ = 1, 130 do
	audio.tick(5)
end
check("包超窗后放弃重试", audio.gave_up_load == true, ("load_calls=%d"):format(load_calls - loads))
local still = load_calls
audio.tick(10)
check("放弃后不再 load_sounds", load_calls == still)
load_fails = 0
audio.music "day"
check("再要曲重开加载窗口", audio.ready == false and audio.gave_up_load == nil)
audio.tick(5)
check("重开后接上包和曲子", audio.ready == true and audio.track == "day")

-- 六、包晚到时 bus 还没建出来：先把音量存进模块，接上后要写回新造的 bus
-- （旧实现只缓存一次 bus 表，空表被缓存后音量/静音永远生效不了）
audio.stop_music(0)
audio.ready = false
audio.buses = nil
audio.gave_up_load = nil
audio.load_wait = 0
audio.load_retry_t = 0
BUS_READY = false
buses = {}
load_fails = 1
check("包又缺失时 init 再失败", audio.init() == false)
audio.set_volume("music", 0.4)
check("bus 未就绪时没有句柄", audio.buses.music == nil, tostring(audio.buses.music))
BUS_READY = true
load_fails = 0
audio.tick(5)
check("包接上后音量写回 bus", audio.ready == true and buses.music ~= nil
	and math.abs(buses.music.volume - 0.4) < 1e-9,
	tostring(buses.music and buses.music.volume))
check("sfx bus 也补建出来", buses.sfx ~= nil)

if failures == 0 then
	print("\nAUDIO OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
