-- Web 边玩边下的门控测试（纯 Lua）。
-- 覆盖两件事：
--   1. 构建产物自洽：gen/data/stream.lua 的包/实体/场景表能覆盖 297 关的实体闭包
--      （有关卡引用、且有骨架的实体必须分到包；否则 Web 上会隐形）；
--   2. 运行时门控：src/boot/assets.lua 的 waiting/ready/timeout 状态机与 install。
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

-- assets.lua 在 require 时读 soluna.platform 决定是否启用；这里假装是 wasm。
package.loaded["soluna"] = { platform = "wasm" }

local ok_stream, stream = pcall(require, "gen.data.stream")
check("gen.data.stream 可加载", ok_stream and type(stream) == "table", "先运行 make assets")
if not (ok_stream and type(stream) == "table") then
	print("")
	print("FAILED: 缺少 gen/data/stream.lua")
	os.exit(1)
end
check("stream.order 从封面包和卡面包开始",
	stream.order and stream.order[1] == "menu" and stream.order[2] == "cards",
	tostring(stream.order and stream.order[1]))
check("stream.common 是第一个战斗包", stream.common == "battle_00", tostring(stream.common))
check("首屏只装 menu 缩略图包",
	stream.boot and #stream.boot == 1 and stream.boot[1] == "menu")
check("stream.mode 合法", stream.mode == "stream" or stream.mode == "all", tostring(stream.mode))
check("每个包带 initial 标记", (function()
	for _, name in ipairs(stream.order or {}) do
		local info = stream.bundles and stream.bundles[name]
		if not info or (info.initial ~= true and info.initial ~= false) then
			return false
		end
	end
	return true
end)())

do
	local missing = {}
	for _, name in ipairs(stream.order) do
		local info = stream.bundles and stream.bundles[name]
		if not info or not info.files or #info.files == 0 then
			missing[#missing + 1] = name
		end
	end
	check("每个包都有文件清单", #missing == 0, table.concat(missing, ","))
end

-- 每个图集条目都要有归属包（否则 sprites.get 永远查不到）
do
	local ok_atlas, atlas = pcall(require, "gen.data.atlas")
	local known = {}
	for _, name in ipairs(stream.order) do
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
	check("atlas 条目的包都在 stream.order 里", n > 0 and #bad == 0,
		("%d 条, bad=%s"):format(n, table.concat(bad, ",", 1, math.min(#bad, 5))))
end

-- 297 关覆盖：有关卡引用且有骨架的实体必须在 stream.entities 里
do
	local ok_units, units = pcall(require, "gen.data.units")
	local ok_su, stage_units = pcall(require, "gen.data.stage_units")
	local ok_st, stages = pcall(require, "gen.data.stages")
	check("gen.data.units/stage_units/stages 可加载", ok_units and ok_su and ok_st,
		"先运行 make data")
	if ok_units and ok_su and ok_st then
		local entities = stream.entities or {}
		local missing, missing_rigs, levels, refs = {}, {}, 0, 0
		local ids
		for id, detail in pairs(stage_units.list or {}) do
			levels = levels + 1
			ids = {}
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
				refs = refs + 1
				local unit = (units.plants and units.plants[eid]) or (units.zombies and units.zombies[eid])
				local has_rig = unit and unit.art and unit.art.rig
				if has_rig and not entities[eid] then
					missing[#missing + 1] = ("%s@%s"):format(tostring(eid), tostring(id))
				end
				if entities[eid] and not entities[eid].rig then
					missing_rigs[#missing_rigs + 1] = tostring(eid)
				end
			end
		end
		table.sort(missing)
		table.sort(missing_rigs)
		check("297 关都进了 stage_units", levels >= 290, tostring(levels))
		check("有骨架的关卡实体都分到了包", #missing == 0,
			("%d 引用, bad=%s"):format(refs, table.concat(missing, ",", 1, math.min(#missing, 5))))
		check("实体条目都带 rig 路径", #missing_rigs == 0,
			table.concat(missing_rigs, ",", 1, math.min(#missing_rigs, 5)))
	end
end

-- 骨架按包聚合：索引指到 tier 表，运行时可 require 一次拿一整层
do
	local ok_idx, idx = pcall(require, "gen.rigs")
	check("gen.rigs 可加载", ok_idx and type(idx) == "table", "先运行 make rigs")
	if ok_idx and type(idx) == "table" then
		-- 单实体图集包也合法。用开场的共享包校验多实体聚合。
		local key = "PeaShooter"
		local info = idx[key]
		check("索引带 tier 字段", info and type(info.tier) == "string", tostring(info and info.tier))
		local ok_tier, tier = pcall(require, info and info.tier)
		check("聚合表可加载且含该实体",
			ok_tier and type(tier) == "table" and type(tier[key]) == "table", tostring(info and info.tier))
		local n = 0
		for _ in pairs(ok_tier and tier or {}) do
			n = n + 1
		end
		check("聚合表是按包而不是单实体", n > 1, tostring(n))
	end
end

-- 场景背景：297 关用到的 sceneKey 都要有包
do
	local ok_su, stage_units = pcall(require, "gen.data.stage_units")
	if ok_su then
		local missing = {}
		for _, detail in pairs(stage_units.list or {}) do
			local key = detail.sceneKey
			if key and not (stream.scenes and stream.scenes[key]) then
				missing[key] = true
			end
		end
		local names = {}
		for k in pairs(missing) do
			names[#names + 1] = k
		end
		table.sort(names)
		check("场景背景都有归属包", #names == 0, table.concat(names, ","))
	end
end

-- ---- 运行时门控 ----
local ensured = {}
package.loaded["src.view.sprites"] = {
	ensure = function(name) ensured[#ensured + 1] = name end,
	bundle = function() return true end,
	get = function() return nil end,
	size = function() return 0, 0 end,
}
package.loaded["src.boot.fonts"] = {
	ensure = function(key) ensured[#ensured + 1] = "font:" .. key end,
}
package.loaded["src.ui.progress"] = { draw = function() end }

local assets = require "src.boot.assets"
assets.poll = 1   -- 测试里每帧都查（默认 6 帧一次）
-- 启用口径：mode=stream（且 wasm / PVZ_STREAM=1）才开
check("assets 启用口径跟 mode 一致", assets.enabled == (stream.mode == "stream"),
	("mode=%s enabled=%s"):format(tostring(assets.mode), tostring(assets.enabled)))
check("assets 读到构建期 mode", assets.mode == stream.mode, tostring(assets.mode))
assets.enabled = true   -- 下面的用例只测状态机，与构建模式无关

do
	-- 单独分包时也要预载每个召唤物，避免共享图集掩盖遗漏。
	local kinds = { "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie" }
	local original = {}
	for _, kind in ipairs(kinds) do
		original[kind] = stream.entities[kind]
		stream.entities[kind] = { bundles = { "test_" .. kind } }
	end
	local need = assets.level_need(nil, {
		kind = "level", sceneKey = "Day", usePlant = { "PeaShooter" }, zombiesToAppear = { "ProtalZombie" },
	})
	local loaded = {}
	for _, name in ipairs(need.bundles) do loaded[name] = true end
	local all_summons = true
	for _, kind in ipairs(kinds) do
		all_summons = all_summons and loaded["test_" .. kind]
		stream.entities[kind] = original[kind]
	end
	check("超时空射手的四种召唤物按需装包", all_summons)
end

do
	local shard, pea = stream.entities.PortalPlant, stream.entities.PortalPea
	stream.entities.PortalPlant = { bundles = { "test_portal_heart" } }
	stream.entities.PortalPea = { bundles = { "test_portal_pea" } }
	local need = assets.level_need(nil, {
		kind = "level", sceneKey = "Day", usePlant = { "PeaShooter" }, zombiesToAppear = { "PortalPolevaulter" },
	})
	local loaded = {}
	for _, name in ipairs(need.bundles) do loaded[name] = true end
	check("含碎片掉落的关卡预载碎片和可融合植物", loaded.test_portal_heart and loaded.test_portal_pea)
	stream.entities.PortalPlant, stream.entities.PortalPea = shard, pea
end

do
	local soluna = package.loaded["soluna"]
	local file = package.loaded["soluna.file"]
	package.loaded["src.boot.assets"] = nil
	package.loaded["soluna"] = { platform = "android" }
	package.loaded["soluna.file"] = { exist = function(path) return path == "apk.dl" end }
	local android = require "src.boot.assets"
	check("Android 默认按需装包", android.enabled == (stream.mode == "stream"))
	check("Android 资源检查读取 APK", android.ready("apk.dl") and not android.ready("missing.dl"))
	for _ = 1, 120 do
		android.tick()
	end
	check("Android 跳过浏览器文件写入探针", not android.degraded)
	package.loaded["src.boot.assets"] = assets
	package.loaded["soluna.file"] = file
	package.loaded["soluna"] = soluna
end

do
	local json = require "3rd.jsonlua.json"
	local messages = {}
	local old_print = print
	assets.reset()
	assets.check = function(path) return path == "present.dl" end
	local need = assets.make_need({ "present.dl", "missing.png" })
	_G.print = function(message) messages[#messages + 1] = message end
	assets.request(need.files, true)
	local gate = assets.gate(need)
	assets.degraded = true
	local degraded_gate = assets.gate(need)
	_G.print = old_print
	local expected = json.encode({ "missing.png" })
	check("预取与门控只请求缺失文件",
		gate ~= nil and messages[1] == "[ASSET-PREFETCH] " .. expected
		and messages[2] == "[ASSET-NEED] " .. expected)
	check("降级后继续请求缺失文件",
		degraded_gate == nil and messages[3] == "[ASSET-NEED] " .. expected)
	assets.reset()
end

do
	local present = {}
	assets.check = function(path) return present[path] == true end
	assets.reset()

	local night_roof = assets.level_need(nil, { kind = "level", sceneKey = "NightRoof", usePlant = { "PeaShooter" }, maxWave = 1 })
	local has_roof_art = false
	for _, name in ipairs(night_roof and night_roof.bundles or {}) do
		has_roof_art = has_roof_art or name == stream.scenes.Travel_roof_night
	end
	check("NightRoof 美术别名预载实际背景包", has_roof_art)
	local need = assets.level_need(1018)
	check("level_need 拿到本关需求", need ~= nil and #need.files > 0,
		need and tostring(#need.files) or "nil")
	if need then
		local has_common, has_cards = false, false
		for _, name in ipairs(need.bundles) do
			has_common = has_common or name == stream.common
			has_cards = has_cards or name == "cards"
		end
		check("本关需求含公共包与 cards", has_common and has_cards)
		local order = {}
		for i, name in ipairs(stream.order) do
			order[name] = i
		end
		local bad = nil
		for _, name in ipairs(need.bundles) do
			if not order[name] then
				bad = name
				break
			end
		end
		check("需求的包都在 stream.order 里", bad == nil, tostring(bad))

		-- 下水换形（*Duck）的部件在独立包（battle_08）里，need 漏掉就一直退立绘：
		-- 站着不动、腿和鞋还在，不像在水里。
		local ok_rules, Rules = pcall(require, "src.battle.rules")
		local detail = require("src.data.catalog").stage_detail(1018) or {}
		local have, missing = {}, {}
		for _, name in ipairs(need.bundles) do
			have[name] = true
		end
		for _, zid in ipairs(detail.zombiesToAppear or {}) do
			local def = ok_rules and Rules.zombies[zid]
			local form = def and def.water_form
			for _, name in ipairs(form and (stream.entities[form] or {}).bundles or {}) do
				if not have[name] then
					missing[#missing + 1] = zid .. "->" .. name
				end
			end
		end
		check("本关需求含下水换形（*Duck）的包", #missing == 0, table.concat(missing, ","))
	end

	-- 1157 的关卡候选里没有这两种实体，Explore 的改派与旗手仍需要素材。
	do
		local needs = {}
		for _, file in ipairs(assets.level_need(1157).files) do
			needs[file] = true
		end
		for _, kind in ipairs({ "NormalZombie", "FlagZombie" }) do
			local info = stream.entities[kind]
			if info and info.rig then
				check("1157 本关需求包含 " .. kind .. " 的骨架", needs[info.rig] == true)
			end
		end
	end

	-- 冒险关没有 Catalog id，门控用所选植物与本关波次计算资源闭包。
	do
		local Adventure = require "src.modes.adventure"
		local lesson = assert(Adventure.plan(1, 0, { 1, 3 }))
		local lesson_files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(lesson)).files) do
			lesson_files[file] = true
		end
		for _, kind in ipairs({ "PeaSunflower", "DoubleShooter", "SplitPea", "GatlingPea" }) do
			check("冒险第 1 关提前装载 " .. kind .. " 的融合骨架",
				lesson_files[assert(stream.entities[kind].rig)] == true)
		end
		local level = assert(Adventure.plan(2, 1, { 1, 3, 5 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, file in ipairs(need.files) do
			files[file] = true
		end
		for _, bundle in ipairs(need.bundles) do
			bundles[bundle] = true
		end
		check("冒险第 2 关按白天场景和卡面装包", bundles[stream.scenes.Day] and bundles.cards)
		local cherry = stream.entities.CherryBomb
		if cherry and cherry.rig then
			check("冒险第 2 关装载新解锁植物的骨架", files[cherry.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(4, 3, { 1, 3 }))
		local files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
			files[file] = true
		end
		for _, kind in ipairs({ "WallNut", "PolevaulterZombie" }) do
			local unit = stream.entities[kind]
			check("冒险第 4 关装载预置植物与撑杆僵尸 " .. kind,
				unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(7, 6, { 1, 3, 13 }))
		local files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
			files[file] = true
		end
		for _, kind in ipairs({ "DollDiamond", "DollGold", "DollSilver", "Present", "Chomper" }) do
			local unit = stream.entities[kind]
			check("第 7 关预载换形与礼盒产物 " .. kind, unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(8, 7, { 1, 3, 5, 7, 9 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		for _, kind in ipairs({ "BucketZombie", "IronPea", "IronNut" }) do
			local unit = assert(stream.entities[kind])
			check("第 8 关预载铁桶道具和融合产物 " .. kind, unit.rig and files[unit.rig])
			for _, name in ipairs(unit.bundles) do
				check("第 8 关预载铁桶相关资源包 " .. name, bundles[name])
			end
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(10, 9, { 1, 19 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		local puff = stream.entities.SmallPuff
		check("冒险第 10 关装载夜景和小喷菇",
			bundles[stream.scenes.Night] and puff and puff.rig and files[puff.rig])
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(13, 12, { 19, 21 }))
		local files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
			files[file] = true
		end
		for _, kind in ipairs({ "TallNut", "GloomShroom", "FootballZombie", "PaperZombie" }) do
			local unit = stream.entities[kind]
			check("第 13 关装载施肥升级与夜战敌人 " .. kind, unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(16, 15, { 21, 31 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local doom_fume = assert(stream.entities.DoomFume)
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		check("第 16 关携带融合材料时预载毁灭大喷菇骨架", doom_fume.rig and files[doom_fume.rig])
		for _, name in ipairs(doom_fume.bundles) do
			check("第 16 关预载毁灭大喷菇贴图包 " .. name, bundles[name])
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(15, 14, { 19, 29 }))
		local files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
			files[file] = true
		end
		for _, kind in ipairs({ "SnowPeaShooter", "IceShroom", "DancerPolZombie", "DancePolZombie2" }) do
			local unit = stream.entities[kind]
			check("第 15 关装载教学植物和伴舞撑杆 " .. kind, unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(17, 16, { 1, 7 }))
		local files, bundles = {}, {}
		local need = assets.level_need(nil, Adventure.assets(level))
		for _, file in ipairs(need.files) do
			files[file] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		for _, kind in ipairs({ "FootballZombie", "TallNutFootball", "HelmetGatling" }) do
			local unit = assert(stream.entities[kind])
			check("第 17 关装载橄榄帽素材 " .. kind, unit.rig and files[unit.rig])
			for _, name in ipairs(unit.bundles) do
				check("第 17 关装载橄榄帽贴图包 " .. name, bundles[name])
			end
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(17, 16, { 19, 33 }))
		local files = {}
		for _, file in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
			files[file] = true
		end
		for _, kind in ipairs({ "JacksonZombie", "DancerPolZombie", "DancePolZombie2",
			"PresentZombie", "RandomPlusZombie", "DoorZombie", "FootballZombie" }) do
			local unit = stream.entities[kind]
			check("第 17 关收齐舞伴、盲盒与开盒产物 " .. kind, unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(19, 18, { 3, 7, 21, 37 }))
		local files, bundles = {}, {}
		local need = assets.level_need(nil, Adventure.assets(level))
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		for _, kind in ipairs({ "TwinFlower", "SunNut", "BigSunShroom", "NutFume" }) do
			local unit = assert(stream.entities[kind])
			check("第 19 关提前装载睡莲自动融合产物 " .. kind, unit.rig and files[unit.rig])
			for _, name in ipairs(unit.bundles) do
				check("第 19 关提前装载融合体的贴图包 " .. name, bundles[name])
			end
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(20, 19, { 7, 39 }))
		local unit = assert(stream.entities.SquashNut)
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		check("第 20 关未选睡莲也提前装载窝瓜坚果骨架", unit.rig and files[unit.rig])
		for _, name in ipairs(unit.bundles) do
			check("第 20 关提前装载窝瓜坚果贴图包 " .. name, bundles[name])
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(21, 20, { 1, 37, 41 }))
		local files, bundles = {}, {}
		local need = assets.level_need(nil, Adventure.assets(level))
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		check("冒险第 21 关装载泳池背景", bundles[stream.scenes.Pool] == true)
		for _, kind in ipairs({ "LilyPad", "ThreePeater", "SnorkleZombie", "ZombieDuck", "ConeZombieDuck", "BucketZombieDuck" }) do
			local unit = stream.entities[kind]
			check("冒险第 21 关装载水路实体 " .. kind, unit and unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(24, 23, { 1, 37, 43, 45 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		for _, kind in ipairs({ "Caltrop", "JalaSpike", "CherrySplit", "SubmarineZombie", "SuperDriver",
			"DriverZombie", "Jalapeno", "DoorZombie" }) do
			local unit = stream.entities[kind]
			check("冒险第 24 关装载骨架 " .. kind, unit and unit.rig and files[unit.rig] == true)
			for _, bundle in ipairs(unit and unit.bundles or {}) do
				check("冒险第 24 关装载部件 " .. kind .. " " .. bundle, bundles[bundle] == true)
			end
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local scenarios = {
			{ level = assert(Adventure.plan(22, 21, { 1 })), kinds = { "SubmarineZombie" } },
			{ level = assert(Adventure.plan(23, 22, { 1 })), kinds = { "SubmarineZombie", "DriverZombie" } },
			{ level = assert(Adventure.plan(25, 24, { 1, 49 })),
				kinds = { "DrownZombie", "SubmarineZombie", "SuperDriver", "DriverZombie", "TorchWood" } },
			{ level = assert(Adventure.plan(25, 24, { 29, 45, 47 })),
				kinds = { "IceCaltrop", "JalaSpike", "SpikeRock", "FireSpikeRock" } },
			{ level = assert(Adventure.plan(26, 25, { 1, 47 })),
				kinds = { "Caltrop", "SpikeRock", "DriverZombie", "SuperDriver", "SubmarineZombie", "DrownZombie" } },
			{ level = assert(Adventure.plan(27, 26)), kinds = { "ThreePeater", "TorchWood", "LilyPad", "Tanglekelp",
				"ElitePaperZombie", "SuperDriver", "SubmarineZombie", "DrownZombie" } },
			{ level = assert(Adventure.plan(28, 27, { 3, 53 })), kinds = { "SunFlower", "SeaShroom", "SunSeaShroom" } },
			{ level = assert(Adventure.plan(36, 35)), kinds = { "Plantern", "Magnetshroom", "LaternMagnet", "MagnetBlover",
				"JackboxPumpkin", "JackboxStar", "PickaxePumpkin", "PickaxeStar" } },
		}
		for _, spec in ipairs(scenarios) do
			local need = assets.level_need(nil, Adventure.assets(spec.level))
			local files = {}
			for _, path in ipairs(need.files) do
				files[path] = true
			end
			for _, kind in ipairs(spec.kinds) do
				local unit = assert(stream.entities[kind])
				check("冒险预载可带入或融合的骨架 " .. kind, unit.rig and files[unit.rig] == true)
				for _, pack in ipairs(unit.bundles) do
					check("冒险预载可带入或融合的素材 " .. kind .. " " .. pack,
						files[("build/atlas/%s.dl"):format(pack)] == true)
				end
			end
		end
		local need = assets.level_need(nil, { kind = "adventure", sceneKey = "NightPool",
			usePlant = { "IceSpikeRock", "CaltropPumpkin" } })
		local files = {}
		for _, path in ipairs(need.files) do files[path] = true end
		for _, kind in ipairs({ "IceSpikeRock", "CaltropPumpkin" }) do
			local fallback = require("src.battle.rules").plant_art_fallback[kind]
			local info = assert(stream.entities[kind] or stream.entities[fallback])
			check("只出场融合形态也预载可用骨架 " .. kind, info.rig and files[info.rig] == true)
			for _, pack in ipairs(info.bundles) do
				check("只出场融合形态也预载可用贴图 " .. kind .. " " .. pack,
					files[("build/atlas/%s.dl"):format(pack)] == true)
			end
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		local level = assert(Adventure.plan(30, 29, { 1, 53, 57 }))
		local need = assets.level_need(nil, Adventure.assets(level))
		local files, bundles = {}, {}
		for _, path in ipairs(need.files) do
			files[path] = true
		end
		for _, name in ipairs(need.bundles) do
			bundles[name] = true
		end
		check("雾夜预载夜晚泳池背景", bundles[stream.scenes.NightPool] == true)
		for _, kind in ipairs({ "Plantern", "LanternCactus", "Blover", "BalloonZombie", "SeaShroom", "Cactus" }) do
			local unit = assert(stream.entities[kind])
			check("雾夜预载所选、演示和出怪的骨架 " .. kind, unit.rig and files[unit.rig] == true)
		end
	end

	do
		local Adventure = require "src.modes.adventure"
		for _, spec in ipairs({
			{ stage = 32, kinds = { "KirovZombie", "JackboxZombie", "BucketZombie" } },
			{ stage = 33, kinds = { "MinerZombie", "PolevaulterZombie", "BalloonZombie" } },
			{ stage = 34, kinds = { "SnowDolphinrider", "MinerZombie" } },
			{ stage = 35, kinds = { "Magnetshroom", "MagnetStar", "SeaMagnet", "MagnetCactus", "Blover",
				"SuperJackboxZombie", "JackboxZombie" } },
			{ stage = 36, kinds = { "IronBalloonZombie", "MagnetCactus", "MagnetStar", "SeaMagnet", "CattailPlant" } },
			{ stage = 37, kinds = { "Pot", "Cabbagepult" }, chosen = "Cabbagepult" },
			{ stage = 38, kinds = { "Pot", "PogoZombie" } },
			{ stage = 39, kinds = { "Pot", "BucketZombie", "Cornpult" }, chosen = "Cornpult" },
			{ stage = 40, kinds = { "Pot", "LadderZombie", "BucketNutZombie" } },
			{ stage = 41, kinds = { "Umbrellaleaf", "CatapultZombie", "BungiZombie", "MachineNutZombie",
				"ImpZombie", "MachineNut-3" },
				chosen = "Umbrellaleaf" },
			{ stage = 42, kinds = { "Cabbagepult", "GoldCabbage", "GoldCorn", "GoldPot", "SuperPogoZombie", "Marigold",
				"RedGargantuar", "ImpZombie" } },
			{ stage = 43, kinds = { "Melonpult", "Gargantuar", "ImpZombie", "TwinFlower", "WinterMelon" },
				chosen = { Melonpult = true, SunFlower = true, IceShroom = true } },
			{ stage = 44, kinds = { "CobCannon", "IronGargantuar", "CherryCatapultZombie" }, chosen = "CobCannon" },
			{ stage = 45, kinds = { "Pot", "Cabbagepult", "Melonpult", "Umbrellaleaf", "IceShroom", "Jalapeno",
				"CatapultZombie", "CherryCatapultZombie", "BungiZombie", "IronGargantuar", "MachineNutZombie", "MachineNut-3" } },
		}) do
			local picks = not Adventure.is_conveyor(spec.stage) and { 1 } or nil
			if spec.chosen then
				for i, card in ipairs(Adventure.cards(spec.stage - 1, spec.stage)) do
					local chosen = spec.chosen == card.kind or type(spec.chosen) == "table" and spec.chosen[card.kind]
					if chosen and not card.secondary then
						picks[#picks + 1] = i
					end
				end
			end
			local level = assert(Adventure.plan(spec.stage, spec.stage - 1, picks))
			local files = {}
			for _, path in ipairs(assets.level_need(nil, Adventure.assets(level)).files) do
				files[path] = true
			end
			for _, kind in ipairs(spec.kinds) do
				local unit = assert(stream.entities[kind])
				check(("第 %d 关预载 %s 骨架"):format(spec.stage, kind), unit.rig and files[unit.rig] == true)
			end
		end
	end

	-- 教程关 usePlant 为空，Build 会退回起步卡组（向日葵/寒冰射手等）；
	-- need 必须按同一份卡组收集包，否则它们的头/射击部件（battle_01）不会装。
	do
		local Catalog = require "src.data.catalog"
		local tutorial
		for _, st in ipairs(Catalog.stages("level") or {}) do
			if st.file == "level1.txt" then
				tutorial = st.id
			end
		end
		check("找到教程关", tutorial ~= nil)
		if tutorial then
			local need = assets.level_need(tutorial)
			local have = {}
			for _, name in ipairs(need and need.bundles or {}) do
				have[name] = true
			end
			local miss = {}
			local ids = { "SunFlower", "SnowPeaShooter", "PeaShooter", "WallNut", "CherryBomb" }
			local ok_build, Build = pcall(require, "src.modes.build")
			if ok_build and Build.starter_deck then
				ids = Build.starter_deck()
			end
			for _, id in ipairs(ids) do
				for _, name in ipairs((stream.entities[id] or {}).bundles or {}) do
					if not have[name] then
						miss[#miss + 1] = id .. "->" .. name
					end
				end
			end
			check("起步卡组资源进 need", #miss == 0, table.concat(miss, ","))
		end
	end

	local gate = assets.gate(assets.make_need({ "a", "b" }, { "battle_00" }, "测试"))
	check("缺文件时挂起", gate ~= nil)
	if gate then
		check("首帧 waiting", gate:update(1 / 60) == "waiting")
		present.a = true
		check("只到一个仍 waiting", gate:update(1 / 60) == "waiting")
		present.b = true
		check("都到齐 ready", gate:update(1 / 60) == "ready")
		local done, total = gate:progress()
		check("进度计数正确", done == 2 and total == 2, ("%s/%s"):format(done, total))
	end

	assets.reset()
	present = {}
	local g2 = assets.gate(assets.make_need({ "z" }, {}, "测试"), { timeout = 0.02 })
	check("超时前 waiting", g2 and g2:update(0.01) == "waiting")
	check("超时后 timeout", g2 and g2:update(0.02) == "timeout")

	-- 降级：连续 strikes 次超时才全局降级（一次抖动不该整局缺资源）
	assets.degraded = false
	assets.timeouts = 0
	assets.strikes = 2
	check("首次超时不降级", assets.note_timeout() == false)
	check("连续超时后降级", assets.note_timeout() == true)
	assets.strict = true
	assets.degraded = false
	assets.timeouts = 0
	assets.note_timeout()
	assets.note_timeout()
	check("strict 模式不降级", assets.degraded == false)
	assets.strict = false
	-- 一次成功门控会把连续计数清零：隔一次失败不会累计降级
	assets.degraded = false
	assets.timeouts = 0
	assets.note_timeout()
	assets.note_ready()
	check("成功后计数清零", assets.note_timeout() == false, tostring(assets.timeouts))
	assets.degraded = true
	check("降级后不再挂起", assets.gate(assets.make_need({ "q" }, {}, "x")) == nil)
	assets.degraded = false

	-- 全就绪时不该挂起
	assets.reset()
	assets.check = function() return true end
	check("全部就绪不用挂起", assets.gate(assets.make_need({ "a" }, {}, "x")) == nil)

	ensured = {}
	assets.install(assets.make_need({}, { "cards" }, "x", { "card" }))
	check("install 载入包与字体", #ensured == 2 and ensured[1] == "cards" and ensured[2] == "font:card",
		table.concat(ensured, ","))

	check("未启用时不挂起", (function()
		assets.enabled = false
		local g = assets.gate(assets.make_need({ "never" }, {}, "x"))
		assets.enabled = true
		return g == nil
	end)())
end

-- ---- App 层门控：preload 未就绪时挂起，就绪后隔一帧才 enter ----
do
	local App = require "src.app"
	local fake_batch = { add = function() end, layer = function() end }
	local app = App.new({ batch = fake_batch, width = 1280, height = 720 })
	local enters = 0
	package.loaded["src.scenes.gate_test"] = {
		preload = function()
			return assets.make_need({ "need.bin" }, { "battle_00" }, "测试")
		end,
		enter = function()
			enters = enters + 1
		end,
		frame = function() end,
	}
	assets.reset()
	local present = {}
	assets.check = function(path) return present[path] == true end

	app:switch "gate_test"
	check("未就绪时挂起（不 enter）", app:top().gate ~= nil and enters == 0)
	app:frame()
	present["need.bin"] = true
	app:frame()
	check("就绪后仍隔一帧", enters == 0, tostring(enters))
	app:frame()
	check("隔一帧后 enter", enters == 1, tostring(enters))
	check("enter 后不再挂起", app:top().gate == nil and not app:top().settle)
end

-- 超时和全局降级都允许进场景，后台继续送到的资源应能在之后使用。
do
	local name = stream.common
	local dl = "build/atlas/" .. name .. ".dl"
	local files = assets.bundle_files(name)
	local present = {}
	local attempts = 0
	package.loaded["soluna"].load_sprites = function(path)
		if path == dl then
			attempts = attempts + 1
			for _, file in ipairs(files) do
				assert(present[file], "缺少图集文件 " .. file)
			end
		end
		return {}
	end
	package.loaded["src.view.sprites"] = nil
	local sprites = require "src.view.sprites"
	local rig = require "src.view.rig"
	local key = "LateStreamRig"
	local tier = "gen.rigs.tier_late_test"
	local tier_path = "gen/rigs/tier_late_test.lua"
	require("gen.rigs")[key] = { tier = tier }
	stream.entities[key] = { bundles = { name } }
	package.preload[tier] = function()
		assert(present[tier_path], "骨架文件尚未到达")
		return { [key] = { clips = {}, parts = {} } }
	end

	assets.reset()
	assets.check = function(path) return present[path] == true end
	assets.timeout = 0
	local App = require "src.app"
	local app = App.new({ batch = { layer = function() end }, width = 1280, height = 720 })
	package.loaded["src.scenes.late_stream_test"] = {
		preload = function()
			return assets.make_need(files, { "cards", name }, "测试")
		end,
		enter = function(self) self.entered = true end,
		frame = function() end,
	}
	for _, path in ipairs(assets.bundle_files("cards")) do
		present[path] = true
	end
	local scene = app:switch "late_stream_test"
	app:frame()
	check("超时只装齐备的图集包", attempts == 0 and sprites.bundle("cards") ~= nil)
	check("超时装包后也隔一帧再进场景", not scene.entered)
	app:frame()
	check("资源晚到时仍能进场景", scene.entered == true)

	assets.degraded = true
	present[dl] = true
	app:switch "late_stream_test"
	app:frame()
	check("只有 .dl 时不装图集包", attempts == 0 and sprites.bundle(name) == nil)
	for _, path in ipairs(files) do
		present[path] = true
	end
	app:switch "late_stream_test"
	app:frame()
	check("图集补齐后重新进场会装包", attempts == 1 and sprites.bundle(name) ~= nil)
	check("骨架文件晚到时暂用兜底", rig.new(key) == nil)
	present[tier_path] = true
	check("骨架文件到达后可以创建实例", rig.new(key) ~= nil)
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "STREAM OK"
