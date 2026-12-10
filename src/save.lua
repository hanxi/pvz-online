-- 存档：通关记录 / 最近关卡 / 设置（纯 Lua，不依赖 soluna）。
--
-- 落盘位置是工作目录下的 save.json（已进 .gitignore），格式是 actboy168/json.lua。
-- 写失败（只读目录、沙箱）只告警不抛错：存档坏了不能让游戏起不来。
local json = require "3rd.jsonlua.json"

local M = {}

M.PATH = "save.json"
M.data = nil

local function empty()
	return {
		version = 1,
		cleared = {},     -- ["1018"] = { stars = 1, time = 123.4 }
		last_stage = nil,
		stats = { plays = 0, wins = 0 },
		settings = {},
	}
end

local function normalize(t)
	local d = empty()
	if type(t) ~= "table" then
		return d
	end
	d.version = tonumber(t.version) or 1
	if type(t.cleared) == "table" then
		for k, v in pairs(t.cleared) do
			local id = tonumber(k) or k
			if type(v) == "table" then
				d.cleared[id] = {
					stars = tonumber(v.stars) or 1,
					time = tonumber(v.time) or 0,
				}
			else
				d.cleared[id] = { stars = 1, time = 0 }
			end
		end
	end
	d.last_stage = tonumber(t.last_stage) or nil
	if type(t.stats) == "table" then
		d.stats.plays = tonumber(t.stats.plays) or 0
		d.stats.wins = tonumber(t.stats.wins) or 0
	end
	if type(t.settings) == "table" then
		for k, v in pairs(t.settings) do
			d.settings[k] = v
		end
	end
	return d
end

function M.load()
	if M.data then
		return M.data
	end
	local f = io.open(M.PATH, "rb")
	if not f then
		M.data = empty()
		return M.data
	end
	local raw = f:read("a")
	f:close()
	local ok, decoded = pcall(json.decode, raw or "")
	if ok and type(decoded) == "table" then
		M.data = normalize(decoded)
	else
		print("[SAVE] save.json 解析失败，按空存档处理")
		M.data = empty()
	end
	return M.data
end

function M.save()
	local d = M.load()
	local ok, raw = pcall(json.encode, d)
	if not ok then
		print("[SAVE] 编码失败: " .. tostring(raw))
		return false
	end
	local f = io.open(M.PATH, "wb")
	if not f then
		print("[SAVE] 无法写入 " .. M.PATH)
		return false
	end
	f:write(raw)
	f:close()
	return true
end

function M.cleared(id)
	local d = M.load()
	return d.cleared[tonumber(id) or id] ~= nil
end

function M.stars(id)
	local d = M.load()
	local rec = d.cleared[tonumber(id) or id]
	return rec and rec.stars or 0
end

function M.cleared_count()
	local d = M.load()
	local n = 0
	for _ in pairs(d.cleared) do
		n = n + 1
	end
	return n
end

function M.mark_play(id)
	local d = M.load()
	d.last_stage = tonumber(id) or id
	d.stats.plays = (d.stats.plays or 0) + 1
	M.save()
end

-- 通关：记录最好成绩（时间越短越好），星星按"没掉割草机 = 3"简化
function M.mark_cleared(id, seconds, stars)
	local d = M.load()
	local sid = tonumber(id) or id
	local prev = d.cleared[sid]
	local rec = {
		stars = math.max(1, math.min(3, stars or 1)),
		time = seconds or 0,
	}
	if prev and prev.stars and prev.stars > rec.stars then
		rec.stars = prev.stars
	end
	if prev and prev.time and prev.time > 0 and rec.time > 0 and prev.time < rec.time then
		rec.time = prev.time
	end
	d.cleared[sid] = rec
	d.stats.wins = (d.stats.wins or 0) + 1
	d.last_stage = sid
	M.save()
	return rec
end

function M.last_stage()
	return M.load().last_stage
end

function M.set(key, value)
	local d = M.load()
	d.settings[key] = value
	M.save()
end

function M.get(key, default)
	local d = M.load()
	local v = d.settings[key]
	if v == nil then
		return default
	end
	return v
end

-- 测试用：清空内存态（不删文件）
function M.reset()
	M.data = nil
end

return M
