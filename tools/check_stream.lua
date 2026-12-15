-- 流式分包门禁（Web 边玩边下）：gen/data/stream.lua 与 build/atlas 是否自洽。
--
-- 和 tests/stream.lua 的区别：那边测运行时门控状态机，这里只查构建产物——
--   * 每个包的文件（.dl + 页图 + 骨架表）真的在磁盘上（防止包改名后残留清单）；
--   * 每个 atlas 条目都有归属包，且归属包在 stream.order 里；
--   * 297 关引用到的、有骨架的实体都分到了包，场景背景都有归属包；
--   * gen/data/stream.lua 与 build/stream_plan.json 两份口径一致（mode/包名/文件集）——
--     前者给 Lua 门控，后者给站点壳预取，错一个就会出现「永远等不到的文件」。
-- 用法：lua tools/check_stream.lua    （make audit-stream）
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

local function exists(path)
	local f = io.open(path, "rb")
	if not f then
		return false
	end
	f:close()
	return true
end

local ok_stream, stream = pcall(require, "gen.data.stream")
check("gen.data.stream 可加载", ok_stream and type(stream) == "table", "先运行 make assets")
if not (ok_stream and type(stream) == "table") then
	print("")
	print("FAILED: 缺少 gen/data/stream.lua")
	os.exit(1)
end

do
	local known, n = {}, 0
	for _, name in ipairs(stream.order or {}) do
		known[name] = true
		n = n + 1
	end
	check("order 里有 cards 与战斗包", known.cards and known[stream.common],
		tostring(stream.common))
	check("mode 合法", stream.mode == "stream" or stream.mode == "all", tostring(stream.mode))

	local missing = {}
	for _, name in ipairs(stream.order or {}) do
		local info = stream.bundles and stream.bundles[name]
		if not info then
			missing[#missing + 1] = name .. "(no entry)"
		else
			for _, path in ipairs(info.files or {}) do
				if not exists(path) then
					missing[#missing + 1] = path
				end
			end
		end
	end
	table.sort(missing)
	check("每包文件都在磁盘上", #missing == 0,
		table.concat(missing, ",", 1, math.min(#missing, 5)))

	-- entities.rig 指向 gen/rigs/tier_<包>.lua（按包聚合），缺了运行时 require 会失败
	local rigs_missing, per_key = {}, 0
	for id, info in pairs(stream.entities or {}) do
		if info.rig and not exists(info.rig) then
			rigs_missing[#rigs_missing + 1] = id .. ":" .. info.rig
		end
		if info.rig and not info.rig:match("^gen/rigs/tier_[%w_]+%.lua$") then
			per_key = per_key + 1
		end
	end
	table.sort(rigs_missing)
	check("实体骨架表都在磁盘上", #rigs_missing == 0,
		table.concat(rigs_missing, ",", 1, math.min(#rigs_missing, 5)))
	check("骨架都走按包聚合（不是逐实体文件）", per_key == 0, tostring(per_key))
end

do
	local ok_atlas, atlas = pcall(require, "gen.data.atlas")
	check("gen.data.atlas 可加载", ok_atlas and type(atlas) == "table")
	local known = {}
	for _, name in ipairs(stream.order or {}) do
		known[name] = true
	end
	local bad, n = {}, 0
	for name, info in pairs(ok_atlas and atlas or {}) do
		n = n + 1
		if not known[info.bundle] then
			bad[#bad + 1] = name .. "->" .. tostring(info.bundle)
		end
	end
	table.sort(bad)
	check("atlas 条目都有归属包", n > 0 and #bad == 0,
		("%d 条, bad=%s"):format(n, table.concat(bad, ",", 1, math.min(#bad, 5))))
end

do
	local ok_units, units = pcall(require, "gen.data.units")
	local ok_su, stage_units = pcall(require, "gen.data.stage_units")
	if not (ok_units and ok_su) then
		check("gen.data.units/stage_units 可加载", false, "先运行 make data")
	else
		local entities = stream.entities or {}
		local missing, levels = {}, 0
		for id, detail in pairs(stage_units.list or {}) do
			levels = levels + 1
			local ids = {}
			for _, field in ipairs { "usePlant", "zombiesToAppear", "izZombies" } do
				for _, v in ipairs(detail[field] or {}) do
					ids[#ids + 1] = v
				end
			end
			for _, field in ipairs { "prePlant", "izPlants" } do
				for _, v in ipairs(detail[field] or {}) do
					ids[#ids + 1] = v.id
				end
			end
			for _, eid in ipairs(ids) do
				local unit = (units.plants and units.plants[eid]) or (units.zombies and units.zombies[eid])
				if unit and unit.art and unit.art.rig and not entities[eid] then
					missing[#missing + 1] = ("%s@%s"):format(tostring(eid), tostring(id))
				end
			end
		end
		table.sort(missing)
		check("297 关都进了 stage_units", levels >= 290, tostring(levels))
		check("有骨架的关卡实体都分到了包", #missing == 0,
			table.concat(missing, ",", 1, math.min(#missing, 5)))

		local no_bg = {}
		for _, detail in pairs(stage_units.list or {}) do
			local key = detail.sceneKey
			if key and not (stream.scenes and stream.scenes[key]) then
				no_bg[key] = true
			end
		end
		local names = {}
		for k in pairs(no_bg) do
			names[#names + 1] = k
		end
		table.sort(names)
		check("场景背景都有归属包", #names == 0, table.concat(names, ","))
	end
end

-- 骨架索引与聚合表对得上：索引里指到同一个 tier 的实体数 == 该表条目数
-- （atlas 与 rigs 两次构建之间 entity_bundles.json 变了会在这里露出来）
do
	local ok_idx, idx = pcall(require, "gen.rigs")
	check("gen.rigs 可加载", ok_idx and type(idx) == "table", "先运行 make rigs")
	if ok_idx and type(idx) == "table" then
		local expect, bad = {}, {}
		for _, info in pairs(idx) do
			expect[info.tier] = (expect[info.tier] or 0) + 1
		end
		for tier, n in pairs(expect) do
			local ok_t, t = pcall(require, tier)
			local m = 0
			for _ in pairs(ok_t and t or {}) do
				m = m + 1
			end
			if not ok_t or m ~= n then
				bad[#bad + 1] = ("%s %d/%d"):format(tier, m, n)
			end
		end
		table.sort(bad)
		check("tier 聚合表条目数与索引一致", #bad == 0,
			table.concat(bad, ",", 1, math.min(#bad, 5)))
	end
end

-- 两份口径交叉校验：Lua 门控读 stream.lua，站点壳预取读 stream_plan.json。
-- 任何一侧多/少一个文件，运行时就可能永远等不到（或白下）。
do
	local ok_json, json = pcall(require, "3rd.jsonlua.json")
	local f = io.open("build/stream_plan.json", "rb")
	local plan
	if ok_json and f then
		local ok, data = pcall(json.decode, f:read("*a"))
		plan = (ok and type(data) == "table") and data or nil
	end
	if f then
		f:close()
	end
	check("build/stream_plan.json 可读", plan ~= nil, "先运行 make assets")
	if plan then
		check("两份 mode 一致", plan.mode == stream.mode,
			("plan=%s stream=%s"):format(tostring(plan.mode), tostring(stream.mode)))

		local tiers, bad = {}, {}
		for _, tier in ipairs(plan.tiers or {}) do
			tiers[tier.name] = tier
			local info = stream.bundles and stream.bundles[tier.name]
			if not info then
				bad[#bad + 1] = tier.name .. "(不在 stream.bundles)"
			elseif (info.initial == true) ~= (tier.initial == true) then
				bad[#bad + 1] = tier.name .. "(initial 不一致)"
			end
		end
		check("plan 的包都在 stream.bundles 里且 initial 一致", #bad == 0,
			table.concat(bad, ",", 1, math.min(#bad, 5)))

		local boot = {}
		for _, name in ipairs(stream.boot or {}) do
			boot[name] = true
		end
		local absent, extra = {}, {}
		for _, name in ipairs(stream.order or {}) do
			local tier = tiers[name]
			local bundle = stream.bundles and stream.bundles[name]
			if tier and boot[name] then
				extra[#extra + 1] = name .. " 首屏包被延迟"
			elseif not (tier or boot[name]) then
				absent[#absent + 1] = name
			elseif tier then
				local listed, own = {}, {}
				for _, path in ipairs(tier.files or {}) do
					listed[path] = true
				end
				for _, path in ipairs((bundle or {}).files or {}) do
					own[path] = true
					if not listed[path] then
						extra[#extra + 1] = name .. " 缺 " .. path
					end
				end
				for path in pairs(listed) do
					-- 允许：本包文件、按包聚合的骨架表、延迟字体
					local ok_rig = path == ("gen/rigs/tier_%s.lua"):format(name)
					local ok_font = path:match("^assets/fonts/[%w._%-]+$") ~= nil
					if not (own[path] or ok_rig or ok_font) then
						extra[#extra + 1] = name .. " 多 " .. path
					end
				end
			end
		end
		table.sort(absent)
		table.sort(extra)
		check("每个包都归入首屏或预取层", #absent == 0,
			table.concat(absent, ",", 1, math.min(#absent, 5)))
		check("预取层文件集与本包一致", #extra == 0,
			table.concat(extra, ",", 1, math.min(#extra, 5)))

		local initial = 0
		for _, tier in ipairs(plan.tiers or {}) do
			if tier.initial then
				initial = initial + 1
			end
		end
		if (tonumber(plan.initial_levels) or 0) > 0 then
			check("小包预置标记非空", initial > 0, tostring(initial))
		else
			check("未开小包预置时不标 initial", initial == 0, tostring(initial))
		end
	end
end

if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "STREAM PLAN OK"
