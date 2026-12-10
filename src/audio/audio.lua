-- 音频：sounds.dl 路径相对工程根，music/sfx 两个 group。
local soluna = require "soluna"

local M = { ready = false }

function M.init()
	local ok = pcall(soluna.load_sounds, "build/audio/sounds.dl")
	M.ready = ok
	if not ok then
		print "warning: build/audio/sounds.dl not loaded (run: make assets)"
	end
	return ok
end

function M.play(name, opts)
	if not M.ready or not name then
		return
	end
	pcall(soluna.play_sound, name, opts)
end

function M.music(name)
	return M.play(name, { loop = true, group = "music" })
end

return M