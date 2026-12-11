-- 音频门禁：BGM 晚到时的重试（Web 边玩边下把音频放在后台层，曲子可能比场景晚）。
--
-- 背景：BGM 已移出首屏 boot（十几 MB），进场景时文件可能还没到，play_sound 会失败。
-- audio.music 记住「想要的曲子」，audio.tick 每帧被 App 调一次、隔 RETRY_INTERVAL 重试，
-- 到货后自动接上；重试有上限，写错的曲名不会无限刷日志。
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

local plays, fail_left = 0, 2
local voice = { playing = function() return true end, stop = function() end }
package.loaded["soluna"] = {
	load_sounds = function() return true end,
	audio_bus = function()
		return { set_volume = function() end }
	end,
	play_sound = function()
		plays = plays + 1
		if fail_left > 0 then
			fail_left = fail_left - 1
			return nil, "file not found"
		end
		return voice
	end,
}

local audio = require "src.audio.audio"
check("init 成功", audio.init() == true)
check("init 后没有目标曲子", audio.want == nil)

audio.music "day"
check("文件缺失时先不报错", plays == 1 and audio.track == nil, ("plays=%d"):format(plays))
check("记下想要的曲子", audio.want == "day")

audio.tick(1.0)
check("不到间隔不重试", plays == 1, ("plays=%d"):format(plays))
audio.tick(1.1)
check("到 2s 重试一次", plays == 2, ("plays=%d"):format(plays))
audio.tick(2.0)
check("文件到货后接上", plays == 3 and audio.track == "day", ("plays=%d"):format(plays))

audio.tick(10)
check("接上后不再重试", plays == 3, ("plays=%d"):format(plays))

-- 重试上限：一直失败时不该无限调用
audio.stop_music(0)
check("stop_music 清掉目标", audio.want == nil and audio.track == nil)
fail_left = 1000
audio.music "night"
local before = plays
for _ = 1, 200 do
	audio.tick(2)
end
check("重试有上限", plays - before <= 31, ("%d 次"):format(plays - before))

if failures == 0 then
	print("\nAUDIO OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
