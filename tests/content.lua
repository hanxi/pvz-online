-- 内容真值层测试：297 关 / 482 植物 / 121 僵尸 / 19 场景的一致性。
-- 纯 Lua，无引擎依赖；`make test` 与 `make audit-content` 都会跑。
package.path = "./?.lua;" .. package.path

local Validate = require "src.data.validate"
local Catalog = require "src.data.catalog"
-- 与 HUD 同一来源（Rules 在 units 之上还做过 id 归并，如 SnowPea → SnowPeaShooter）
local Rules = require "src.battle.rules"

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local report = Validate.run()
local stats = report.stats or {}

print(("content: stages=%d level=%d iz=%d convay=%d plants=%d zombies=%d scenes=%d missing_art=%d"):format(
	stats.stages or 0, stats.level or 0, stats.customIZ or 0, stats.convay or 0,
	stats.plants or 0, stats.zombies or 0, stats.scenes or 0, stats.missing_art or 0))

for i, err in ipairs(report.errors or {}) do
	print(("  FAIL  [%02d] %s"):format(i, err))
end
check("内容校验无错误", report.ok, ("%d errors"):format(#(report.errors or {})))

local warnings = report.warnings or {}
if #warnings > 0 then
	print(("  warn  %d 条警告（缺资源/字段，不阻塞）："):format(#warnings))
	for i = 1, math.min(10, #warnings) do
		print(("        - %s"):format(warnings[i]))
	end
end

-- 关键真值抽查：这些数字来自 APK 数据，改坏了应该立刻发现。
check("关卡数 = 297", stats.stages == 297, tostring(stats.stages))
check("植物挑战 = 205", stats.level == 205, tostring(stats.level))
check("IZ = 92", stats.customIZ == 92, tostring(stats.customIZ))
check("传送带关卡 = 42", stats.convay == 42, tostring(stats.convay))
check("植物闭包 = 482", stats.plants == 482, tostring(stats.plants))
check("僵尸闭包 = 121", stats.zombies == 121, tostring(stats.zombies))
check("场景 >= 19", (stats.scenes or 0) >= 19, tostring(stats.scenes))

-- 列表页顺序：按文件名里的关卡序（小关在前），不是 client id。
-- 回归背景：level1.txt 在 client-levels 里没有 id，旧生成器造出 100000+ 的 id，
-- 把唯一的入门关排到了 205 个植物挑战关的最后。
do
        local function ordered(list, name)
                local ok = true
                for i = 2, #list do
                        if (list[i].order or list[i].id) < (list[i - 1].order or list[i - 1].id) then
                                ok = false
                                break
                        end
                end
                check(name .. "按关卡序排列", ok)
                return ok
        end

        local levels = Catalog.stages("level") or {}
        check("冒险关卡非空", #levels > 0, tostring(#levels))
        check("冒险第一关是 level1", levels[1] and levels[1].file == "level1.txt",
                levels[1] and tostring(levels[1].file) or "nil")
        ordered(levels, "冒险关卡")

        local iz = Catalog.stages("customIZ") or {}
        check("我是僵尸第一关是第 1 章", iz[1] and iz[1].file == "101CustomIZ1_光茵荏苒.txt",
                iz[1] and tostring(iz[1].file) or "nil")
        ordered(iz, "我是僵尸")
end

do
	local stage = Catalog.stage(101)
	check("关卡 101 可查", stage ~= nil and stage.kind == "customIZ", stage and stage.kind or "nil")
	check("关卡 101 场景 = IZDay", stage ~= nil and stage.sceneKey == "IZDay", stage and stage.sceneKey or "nil")
	local detail = Catalog.stage_detail(101)
	check("关卡 101 有预置植物", detail ~= nil and #(detail.izPlants or {}) > 0, tostring(detail and #(detail.izPlants or {})))
end

do
	local plant = Catalog.plant "SunFlower"
	check("向日葵数值", plant ~= nil and plant.cost == 50 and plant.cd == 7.5, plant and ("%s/%s"):format(tostring(plant.cost), tostring(plant.cd)))
	check("向日葵有骨架", plant ~= nil and plant.art and plant.art.rig ~= nil, plant and tostring(plant.art and plant.art.rig))

	local zombie = Catalog.zombie "NormalZombie"
	check("普僵血量 270", zombie ~= nil and zombie.hp == 270, zombie and tostring(zombie.hp))
	check("普僵有速度格值", zombie ~= nil and type(zombie.speedCells) == "number", zombie and tostring(zombie.speedCells))
end

do
	local day = Catalog.scene "Day"
	check("Day 场景几何", day ~= nil and day.rows == 5 and day.grid.cw == 153, day and tostring(day.grid and day.grid.cw))
	local pool = Catalog.scene "Pool"
	check("Pool 是 6 行", pool ~= nil and pool.rows == 6, pool and tostring(pool.rows))
	local river = Catalog.scene "River"
	check("River 水面逐格记录 16 格", river ~= nil and river.waterCells and #river.waterCells == 16)
end

-- 图集清单（gen/data/atlas.lua）：包名是 cards / battle_XX（Web 边玩边下按关卡首用分包），
-- UI 已自绘，不再有 ui 包；部件名必须是 p<sid> 且落在 battle* 包里
do
	local ok, atlas = pcall(require, "gen.data.atlas")
	check("atlas.lua 可加载", ok and type(atlas) == "table")
	local function is_battle(bundle)
		return type(bundle) == "string" and bundle:match("^battle") ~= nil
	end
	local bundles, parts, bad = {}, 0, nil
	for name, info in pairs(atlas or {}) do
		bundles[info.bundle] = (bundles[info.bundle] or 0) + 1
		if name:match("^p%d+$") then
			parts = parts + 1
			if not is_battle(info.bundle) then
				bad = bad or name
			end
		elseif name:match("^preview_") then
			if info.bundle ~= "menu" or info.w > 560 or info.h > 560 then
				bad = bad or name
			end
		elseif info.bundle ~= "cards" and not is_battle(info.bundle) then
			bad = bad or name
		end
	end
	check("封面缩略图放在 menu，其余图集沿用 cards/battle*", bad == nil, tostring(bad))
	check("冒险的五种场景都有封面缩略图", bundles.menu == 5
		and atlas.preview_Day and atlas.preview_Night and atlas.preview_Pool
		and atlas.preview_NightPool and atlas.preview_Roof)
	check("atlas 含 cards/battle_00", bundles.battle_00 and bundles.cards,
		("%s/%s"):format(tostring(bundles.battle_00), tostring(bundles.cards)))
	check("atlas 有骨骼部件", parts > 0, tostring(parts))
	for _, name in ipairs { "fx_sun_Sun1_19523", "fx_mower", "bg_Day" } do
		local info = atlas and atlas[name]
		check("atlas 含 " .. name, info ~= nil and info.w > 0,
			info and ("%s %dx%d"):format(info.bundle, info.w, info.h) or "nil")
	end
	local cleaner = atlas and atlas.fx_mower_pool_cleaner
	check("小游艇随 battle_00 加载", cleaner and cleaner.bundle == "battle_00"
		and cleaner.w > 0 and cleaner.h > 0)

	-- 割草机/清洁车的骨架（清单 props 段 → gen/rigs + 部件）。它们没有关卡引用，
	-- 按普通实体分包会落到 battle_extra（正常流程不下载），所以必须跟 fx 一起进第一包。
	local okr, rigs = pcall(require, "gen.rigs")
	for _, key in ipairs { "LawnMower", "PoolCleaner" } do
		local meta = okr and rigs and rigs[key]
		check("gen/rigs 含 " .. key, meta ~= nil and (meta.height or 0) > 0,
			meta and tostring(meta.height) or "nil")
		check(key .. " 骨架随 battle_00 加载", meta ~= nil and meta.bundle == "battle_00",
			meta and tostring(meta.bundle) or "nil")
		local okt, tier = pcall(require, meta and meta.tier or "gen.rigs")
		local body = okt and tier and tier[key]
		check(key .. " 骨架数据有部件", body ~= nil and #(body.parts or {}) > 0,
			body and tostring(#(body.parts or {})) or "nil")
		-- 部件贴图必须真的进了图集，否则骨架画不出来
		local missing = nil
		for _, part in ipairs((body or {}).parts or {}) do
			if part.sprite > 0 and not (atlas and atlas["p" .. part.sprite]) then
				missing = part.sprite
				break
			end
		end
		check(key .. " 部件都在图集里", body ~= nil and missing == nil, tostring(missing))
	end

	-- 卡面命名：cards 包的条目名必须直接是实体 key——HUD 走 sprites.get(card.kind)，
	-- 一旦打包名带上 ui_/fx_ 前缀或写错别名，卡面就只剩底卡与价格。
	local cards, bad_card = 0, {}
	for name, info in pairs(atlas or {}) do
		if info.bundle == "cards" then
			cards = cards + 1
			if not (Rules.plants[name] or Rules.zombies[name]) then
				bad_card[#bad_card + 1] = name
			end
		end
	end
	table.sort(bad_card)
	check("cards 包条目都是实体 key", cards > 0 and #bad_card == 0,
		("cards=%d bad=%s"):format(cards, table.concat(bad_card, ",", 1, math.min(#bad_card, 5))))
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "CONTENT OK"
