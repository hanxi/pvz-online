-- 关卡台账（docs/parity-levels.md）：297 关的口径、构成与逐关速览。
--
-- 用法：lua tools/report_levels.lua [输出路径]
-- 数据全部从 gen/data 经 src/data/catalog.lua 读，和游戏运行时同一套口径；
-- 改完数据重跑本脚本即可，不要手改生成出来的 md。
package.path = "./?.lua;" .. package.path

local Catalog = require "src.data.catalog"
local Build = require "src.modes.build"

local OUT = arg[1] or "docs/parity-levels.md"

local stages = Catalog.stages()
local rows = {}
local by_chapter = {}

local function chapter_of(id)
	return math.floor(id / 100)
end

for _, stage in ipairs(stages) do
	local detail = Catalog.stage_detail(stage.id)
	local level = Build.plan(stage.id)
	local iz = stage.kind == "customIZ"
	local waves = 0
	local zombies = 0
	for _, w in ipairs((level and level.waves) or {}) do
		waves = waves + 1
		zombies = zombies + #(w.list or {})
	end
	local ch = chapter_of(stage.id)
	local bucket = by_chapter[ch]
	if not bucket then
		bucket = { n = 0, waves = 0, zombies = 0, pre = 0, levels = 0, iz = 0, scenes = {}, rows = 0 }
		by_chapter[ch] = bucket
	end
	bucket.n = bucket.n + 1
	bucket.waves = bucket.waves + waves
	bucket.zombies = bucket.zombies + zombies
	bucket.pre = bucket.pre + #((detail and detail.prePlant) or {}) + #((detail and detail.izPlants) or {})
	bucket.scenes[stage.sceneKey or "?"] = true
	if iz then
		bucket.iz = bucket.iz + 1
	else
		bucket.levels = bucket.levels + 1
		bucket.rows = bucket.rows + ((level and level.board and level.board.rows) or 0)
	end
	rows[#rows + 1] = {
		id = stage.id,
		name = stage.name or stage.file or "?",
		kind = iz and "IZ" or "关卡",
		scene = stage.sceneKey or "?",
		rows = level and level.board and level.board.rows or 0,
		cols = level and level.board and level.board.cols or 0,
		waves = waves,
		zombies = zombies,
		deck = #((level and level.deck) or {}),
		izPlants = #((level and level.izPlants) or {}),
		izZombies = #((level and level.izZombies) or {}),
		sun = level and level.sun or 0,
		redline = level and level.redlineColumn or nil,
	}
end

local out = {}
local function w(fmt, ...)
	out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
end

w("# 关卡台账（297 关）")
w("")
w("生成方式：`make parity`（`lua tools/report_levels.lua`）。数据来自 `gen/data/stages.lua` +")
w("`gen/data/stage_units.lua`，经 `src/data/catalog.lua` 读，和游戏运行时同一套口径；**不要手改本文**。")
w("")
w("## 口径")
w("")
w("- 297 关 = **205 普通关**（客户端植物挑战关，`kind=level`）+ **92 我是僵尸关**（`kind=customIZ`）。")
w("- 波次不是逐波真值（客户端只给 `maxWave`）：按 `modes/build.lua` 的固定调度生成，")
w("  `firstWaveCountdown + (i-1) × nextWaveInterval`，第 10/20/… 波与末波为大波。")
w("- 实体闭包 = `usePlant ∪ prePlant ∪ izPlants` 与 `zombiesToAppear ∪ izZombies`（482 植物 / 121 僵尸）。")
w("- 客户端格子坐标是 0-based，构建时 +1；IZ 的 `redlineColumn` 同样 +1 后作为最左可投放列。")
w("- 全部关卡都能构建并在无输入下跑满 1800 tick 不抛错（`make verify-levels`）。")
w("")
w("## 分章汇总")
w("")
w("| 章 | 关数 | 普通关 | IZ 关 | 波次合计 | 出怪合计 | 预置植物 | 场景 |")
w("| --- | --- | --- | --- | --- | --- | --- | --- |")
local chapters = {}
for ch in pairs(by_chapter) do
	chapters[#chapters + 1] = ch
end
table.sort(chapters)
local total = { n = 0, levels = 0, iz = 0, waves = 0, zombies = 0, pre = 0 }
for _, ch in ipairs(chapters) do
	local b = by_chapter[ch]
	local scenes = {}
	for s in pairs(b.scenes) do
		scenes[#scenes + 1] = s
	end
	table.sort(scenes)
	w("| %d | %d | %d | %d | %d | %d | %d | %s |", ch, b.n, b.levels, b.iz,
		b.waves, b.zombies, b.pre, table.concat(scenes, " "))
	total.n = total.n + b.n
	total.levels = total.levels + b.levels
	total.iz = total.iz + b.iz
	total.waves = total.waves + b.waves
	total.zombies = total.zombies + b.zombies
	total.pre = total.pre + b.pre
end
w("| **合计** | **%d** | **%d** | **%d** | **%d** | **%d** | **%d** | |",
	total.n, total.levels, total.iz, total.waves, total.zombies, total.pre)
w("")
w("## 普通关（205）")
w("")
w("| 关卡 | 名称 | 场景 | 行×列 | 波次 | 出怪 | 卡池 | 初始阳光 |")
w("| --- | --- | --- | --- | --- | --- | --- | --- |")
for _, r in ipairs(rows) do
	if r.kind == "关卡" then
		w("| %d | %s | %s | %d×%d | %d | %d | %d | %d |",
			r.id, r.name, r.scene, r.rows, r.cols, r.waves, r.zombies, r.deck, r.sun)
	end
end
w("")
w("## 我是僵尸（92）")
w("")
w("| 关卡 | 名称 | 场景 | 行 | 初始阳光 | 红线列 | 防守植物 | 僵尸卡 |")
w("| --- | --- | --- | --- | --- | --- | --- | --- |")
for _, r in ipairs(rows) do
	if r.kind == "IZ" then
		w("| %d | %s | %s | %d | %d | %s | %d | %d |",
			r.id, r.name, r.scene, r.rows, r.sun,
			r.redline and tostring(r.redline + 1) or "-", r.izPlants, r.izZombies)
	end
end
w("")
w("## 已知数据特例")
w("")
w("- `100093`（`level1.txt`，levelType 11）是客户端里唯一一条「冒险教程」数据：")
w("  `zombiesToAppear = [0]`（只有普僵）、`maxWave = 20`、没有卡池/起始阳光字段（走 50 阳光 + 起步卡组）。")
w("  按客户端 maxWave 忠实展开后有 94 只普僵，比原版 1-1 重得多；自动打法会在第 14 波左右失守，")
w("  属于数据本身的难度，不是机制 bug（`make verify-levels` 只保证它能跑不炸）。")
w("- IZ 章节（1xx/2xx…）没有波次，`波次/出怪` 两列为 0 属正常：出怪来自玩家手里的僵尸卡。")
w("")
w("IZ 的规则细节、难度基线与已知限制见 [iz-balance.md](iz-balance.md)。")

local fh, err = io.open(OUT, "w")
if not fh then
	io.stderr:write(("写不进 %s: %s\n"):format(OUT, tostring(err)))
	os.exit(1)
end
fh:write(table.concat(out, "\n"))
fh:write("\n")
fh:close()
print(("写好了 %s（%d 关 / %d 波 / %d 出怪）"):format(OUT, total.n, total.waves, total.zombies))
