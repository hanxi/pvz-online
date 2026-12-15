-- 中英文界面文案（UI chrome）。植物/僵尸名走 gen/data/units.lua 的 en 字段，
-- 关卡名保留客户端中文原名（生成数据，不在这里硬翻）。
--
-- 语言落 save.json 的 settings.lang；切换语言后由 src/boot/fonts.lua 重新选字体，
-- 场景调用 text.init 重建样式（设置页负责调用），text.clear 清 label 缓存。
local Save = require "src.save"

local M = {}

local SUPPORTED = { zh = true, en = true }

local DICT = {
	zh = {
		["app.title"] = "植物大战僵尸",
		["app.subtitle"] = "冒险闯关 · 植物融合 · 我是僵尸",
		["app.meta"] = "SOLUNA · LUA 复刻",
		["menu.adventure"] = "冒险模式",
		["menu.continue"] = "继续上次",
		["menu.settings"] = "设置",
		["menu.almanac"] = "图鉴",
		["menu.shop"] = "商店",
		["menu.garden"] = "禅境花园",
		["menu.achievements"] = "成就",
		["menu.match"] = "联机对战",
		["menu.no_record"] = "还没有游玩记录，先去选关吧",
		["meta.back"] = "返回",
		["meta.coins"] = "金币 %d",
		["meta.empty"] = "暂无内容",
		["almanac.plants"] = "植物",
		["almanac.zombies"] = "僵尸",
		["almanac.all"] = "全部",
		["almanac.filter"] = "筛选：%s",
		["almanac.loading"] = "正在准备图鉴",
		["almanac.count"] = "%d 个条目",
		["almanac.back_to_units"] = "返回列表",
		["almanac.overview"] = "资料",
		["almanac.obtain"] = "如何获得",
		["almanac.combine"] = "能做成什么",
		["almanac.upgrade"] = "本作叠种升级",
		["almanac.reference"] = "融合版资料",
		["almanac.ordered"] = "有顺序 · 融合版资料",
		["almanac.no_recipes"] = "暂无配方资料",
		["almanac.hp"] = "生命 %s",
		["almanac.hp_total"] = "总韧性 %s",
		["almanac.armor"] = "第一层防具 %s · 第二层防具 %s",
		["almanac.cooldown"] = "冷却 %s 秒",
		["almanac.cost"] = "%s 阳光",
		["almanac.gain"] = "获得 %s 阳光",
		["almanac.iz_cost"] = "我是僵尸 · %s 阳光",
		["almanac.speed"] = "移动 %s 格/秒",
		["almanac.attack"] = "基础攻击 %s",
		["almanac.attack_interval"] = "攻击间隔 %s 秒",
		["almanac.production"] = "每 %s 秒产出 %s 阳光",
		["almanac.environment"] = "环境 · %s",
		["almanac.target"] = "索敌 · %s",
		["almanac.area"] = "伤害范围 · %s",
		["almanac.resist"] = "抗性 · %s",
		["almanac.special_damage"] = "特殊伤害 · %s",
		["almanac.aliases"] = "别名 · %s",
		["almanac.adventure_starter"] = "冒险初始可选",
		["almanac.adventure_reward"] = "冒险第 %d 关通关后解锁",
		["almanac.water_form"] = "入水形态 · %s",
		["almanac.usePlant"] = "卡池有这株植物",
		["almanac.prePlant"] = "场上预置这株植物",
		["almanac.izPlants"] = "对手阵容有这株植物",
		["almanac.izZombies"] = "可用这只僵尸",
		["almanac.zombiesToAppear"] = "出怪候选包含这只僵尸",
		["almanac.play"] = "游玩此关",
		["shop.buy"] = "购买",
		["shop.owned"] = "持有 %d",
		["garden.water"] = "浇水",
		["garden.fertilize"] = "施肥",
		["garden.weed"] = "除草",
		["garden.harvest"] = "收获",
		["garden.full"] = "成熟",
		["garden.weed_mark"] = "杂草",
		["achievements.claim"] = "领取",
		["achievements.claimed"] = "已领取",
		["achievements.locked"] = "未解锁",
		["achievements.unlocked"] = "成就解锁：%s",
		["achievements.reward"] = "奖励 +%d 金币",
		["achievements.coins"] = "%d 金币",
		["match.title"] = "联机对战",
		["match.room"] = "房间码",
		["match.connect"] = "连接",
		["match.cancel"] = "断开",
		["match.input"] = "输入 4 位房间码",
		["match.connecting"] = "连接中…",
		["match.waiting"] = "等待对端…",
		["match.started"] = "开局，正在进入战斗…",
		["match.peer_left"] = "对端已离开",
		["match.hint"] = "同一房间码的两人进入同一局；阳光共享、各种自己半场。",
		["match.server"] = "服务器 %s",
		["match.error"] = "连接失败",
		["menu.stats"] = "冒险 · 第 %d 周目 · 第 %d 关",
		["menu.footer"] = "assets / data 快照 · 构建期转码 · 系统字体",
		["menu.kicker"] = "阳光、草地、一点点麻烦。",
		["menu.keep"] = "守住草坪。",
		["menu.mischief"] = "制造一点小麻烦",
		["menu.turf"] = "草坪",

		["levels.title"] = "精选挑战",
		["levels.stats"] = "已通关 %d / %d",
		["levels.tab.plants"] = "植物挑战",
		["levels.tab.iz"] = "我是僵尸",
		["levels.back"] = "返回",
		["levels.cleared"] = "已通关",
		["levels.settings"] = "设置",
		["challenge.1034"] = "从传送带取卡，用寒冰射手减速，给双发射手争取输出时间。",
		["challenge.1021"] = "利用预置的小喷菇阵，补上坚果防线，再练习把小喷菇种密。",
		["challenge.1288"] = "用传送带补齐火力，让豌豆穿过火炬树桩。",
		["challenge.1172"] = "用大蒜把僵尸赶往相邻行，让大喷菇集中火力。",
		["challenge.1313"] = "在大泳池用睡莲承托陆生植物，用水草坚果应对水路敌人。",
		["challenge.1203"] = "用睡莲和花盆分别处理水路和屋顶，发挥玉米投手的抛射。",
		["challenge.1206"] = "把坚果保护伞放到需要保护的位置，应对投射物。",
		["challenge.1369"] = "在屋顶用坚果拖住重甲敌人，搭配玉米和西瓜投手。",
		["challenge.101.title"] = "先赚阳光",
		["challenge.101"] = "先啃向日葵补足阳光，再派撑杆僵尸绕过前排。",
		["challenge.404.title"] = "空中突破",
		["challenge.404"] = "比较普通气球与铁气球，试着避开仙人掌的防空火力。",
		["challenge.417.title"] = "水陆分攻",
		["challenge.417"] = "让海豚从水路进攻，用矿工或陆行潜艇处理陆路。",
		["challenge.503.title"] = "屋顶换行",
		["challenge.503"] = "观察蒜系植物把僵尸赶往哪一行，再选新的投放位置。",
		["battle.back_almanac"] = "返回图鉴",
		["levels.empty"] = "暂无内容",

		["battle.pause"] = "暂停",
		["battle.resume"] = "继续",
		["battle.glove_hint"] = "先点植物，再点目标格",
		["battle.fertilizer"] = "肥料",
		["battle.hammer"] = "锤子 [4]",
		["battle.hammer_time"] = "锤子 %ds",
		["battle.hammer_wait"] = "锤子冷却中",
		["battle.fertilizer_hint"] = "点击一格植物施肥",
		["battle.fertilizer_wait"] = "肥料尚未补充",
		["battle.fertilizer_target"] = "这格植物暂无施肥效果",
		["battle.tips_page"] = "点击继续 %d/%d",
		["battle.tips_close"] = "点击关闭",
		["battle.tips_title"] = "关卡提示",
		["battle.paused"] = "已暂停",
		["battle.pause_hint"] = "ESC 继续 · R 重开本关",
		["battle.restart"] = "重开本关",
		["battle.quit"] = "退出战斗",
		["battle.win"] = "胜利！",
		["battle.win_sub"] = "僵尸清空，草坪守住了",
		["battle.lose"] = "僵尸吃掉了你的脑子",
		["battle.lose_sub"] = "割草机用完了",
		["battle.result_hint"] = "R 重开 · ESC 返回",
		["battle.next"] = "下一关",
		["battle.retry"] = "重试",
		["battle.back_select"] = "返回选关",
		["battle.match_back"] = "返回联机",
		["battle.wave"] = "%d / %d 波",
		["battle.iz_status"] = "脑子 %d/%d · 剩余植物 %d",
		["battle.ready"] = "准备…",
		["battle.set"] = "安放…",
		["battle.go"] = "开战！",
		["adventure.stage"] = "冒险 · 第 %d 关",
		["adventure.choose"] = "选择本关携带的植物",
		["adventure.round"] = "第 %d 周目",
		["adventure.next_round"] = "进入下一周目",
		["adventure.dave_choose"] = "戴夫选了七张主卡，你可以补选三张",
		["adventure.dave_locked"] = "戴夫选定的卡不能取消",
		["adventure.dave_card"] = "戴夫 %d",
		["adventure.card_count"] = "已选 %d / %d 张",
		["adventure.card_limit"] = "最多携带 %d 张植物卡",
		["adventure.main"] = "主卡 · %d 阳光",
		["adventure.secondary"] = "副卡 · %d 阳光",
		["adventure.main_compact"] = "主卡 %d",
		["adventure.secondary_compact"] = "副卡 %d",
		["adventure.secondary_badge"] = "副",
		["adventure.requires_plant"] = "本关需携带%s",
		["adventure.plant_first"] = "先种%s",
		["adventure.move_first"] = "先用手套移动植物",
		["adventure.need_main"] = "先选主卡",
		["adventure.need_card"] = "至少选择一张植物卡",
		["adventure.start"] = "开始战斗",
		["adventure.back"] = "返回主菜单",
		["adventure.reselect"] = "重新选卡",
		["adventure.claim"] = "领取并继续",
		["adventure.reward"] = "本关奖励 %s",
		["adventure.reward_separator"] = "、",
		["adventure.glove_reward"] = "本关奖励 手套",
		["adventure.fertilizer_reward"] = "本关奖励 肥料",
		["adventure.hammer_reward"] = "本关奖励 锤子",
		["adventure.freeze_lesson"] = "观察冰系植物。冰弹命中会累积冻结值，冰豆对冻住的僵尸造成四倍伤害。",
		["adventure.freeze_intro"] = "冰系植物能在攻击时累积冻结值。",
		["adventure.freeze_resistance"] = "每次冻住僵尸，下次冻结它所需的冻结值都会提高。",
		["adventure.fertilizer_intro"] = "肥料已解锁，草坪左上方会定期出现肥料袋。",
		["adventure.fertilizer_growth"] = "给阳光菇施肥，可以加快它长大。",
		["adventure.fertilizer_chew"] = "肥料也能缩短大嘴花的消化时间。",
		["adventure.fertilizer_phase"] = "试试用一袋肥料，让植物进入下一阶段。",
		["adventure.fertilizer_upgrade"] = "拾起场上的肥料袋，再点击练习坚果。",
		["adventure.fertilizer_upgrade_done"] = "坚果已升为高坚果。肥料可以升级部分植物。",
		["adventure.fertilizer_heal"] = "给受伤的大嘴坚果施肥，恢复它的韧性。",
		["adventure.fertilizer_heal_done"] = "大嘴坚果的韧性已回满。",
		["adventure.night_lesson_done"] = "首波即将来袭，开始布置防守。",
		["adventure.doom_lesson"] = "把大喷菇和毁灭菇叠种在同一格。点击融合后的毁灭大喷菇，可喷击本行前方的僵尸。每次喷击后需等 30 秒。",
		["adventure.helmet_lesson"] = "橄榄高坚果僵尸受伤后会掉下橄榄帽。捡起帽子，再点一株高坚果，就能给它装上防具。",
		["adventure.gloom_lesson"] = "把忧郁菇卡放到大喷菇上升级。忧郁菇会向周围连续喷击四次。",
		["adventure.pool_lesson"] = "先在水路种睡莲，再在上面种向日葵等陆生植物。染色的睡莲会定期在原格尝试长出对应的植物。",
		["adventure.kelp_intro"] = "三线水草射手发出的水草弹会减慢水中的僵尸。",
		["adventure.kelp_lesson"] = "观察机械海豚的韧性。水草弹会叠加缠绕，累积后造成百分比伤害。",
		["adventure.kelp_lesson_end"] = "机械海豚已被击沉。准备迎接第一波僵尸。",
		["adventure.heat_intro"] = "观察踩到火焰地刺和普通地刺的僵尸。",
		["adventure.heat_damage"] = "火焰地刺使僵尸红温。红温僵尸承受的伤害增加 50%。",
		["adventure.heat_spread"] = "红温僵尸死亡时会对附近造成 100 伤害，并传播红温。",
		["adventure.spikerock_lesson"] = "先种地刺，再用地刺王卡片升级。",
		["adventure.sun_sea_lesson"] = "在海蘑菇上叠种向日葵，阳光海蘑菇长大后会产出更多阳光。",
		["adventure.lumos_fog"] = "迷雾遮住草坪右侧。路灯花能照亮它附近的草坪。",
		["adventure.lumos_light"] = "路灯花还会为一部分植物提供光照加成。",
		["adventure.lumos_radius"] = "以路灯花为中心的九格内，每格获得一级光照。",
		["adventure.lumos_fusion"] = "路灯花和仙人掌可以融合。一级光照让流光仙人掌打到三只僵尸。",
		["adventure.lumos_compare"] = "比较上下两路。三株路灯花叠出三级光照，尖刺不限穿透，伤害翻倍。",
		["adventure.lumos_end"] = "首波将在五秒后到来。可用仙人掌击落气球僵尸。",
		["adventure.hammer_lesson"] = "按 4 或点击锤子，再点击草坪。击中僵尸才开始 60 秒冷却。",
		["adventure.magnet_intro"] = "观察草坪上的磁力植物，看看它们怎样连成一组。",
		["adventure.magnet_neighbors"] = "横、竖或斜向相邻的磁力植物之间会出现白线。",
		["adventure.magnet_chain"] = "海磁力菇能把连线延伸到水路。",
		["adventure.magnet_group"] = "磁性杨桃沿着连线加入左边的磁力组。",
		["adventure.magnet_split"] = "右边两株植物离得较远，组成了另一组。",
		["adventure.magnet_join"] = "在中间补种海磁力菇，两组就连到一起了。",
		["adventure.magnet_end"] = "磁力连接能强化部分植物。准备迎战！",
		["adventure.gold_intro"] = "金盏花会产出钱币。用钱币可升级银色植物。",
		["adventure.gold_lesson"] = "点击金咖啡豆或按 E，然后点击银卷心菜投手。升级消耗 1000 钱币，并触发一次大招。",
		["adventure.gold_upgrade"] = "给金色植物使用金咖啡豆也能触发大招。花费钱币会补充阳光。",
		["adventure.pea_plant_sun"] = "先在草坪上种一株向日葵。",
		["adventure.pea_fuse_sun"] = "选中豌豆射手，再点向日葵，把两株植物融合。",
		["adventure.pea_practice"] = "用顶栏的练习卡，把豌豆射手叠成机枪射手。",
		["adventure.fusion_targets"] = "拿起植物卡后，可以融合的格子会亮起。",
		["adventure.nut_fusion"] = "把向日葵种到受伤的坚果上，就能得到满韧性的阳光坚果。",
		["adventure.glove_intro"] = "手套已解锁，可以调整场上植物的位置。",
		["adventure.glove_move"] = "用手套把植物移到空格，或移到可融合的植物上。",
		["adventure.glove_practice"] = "用手套把示范的双子向日葵移到草坪左半边。",
		["adventure.glove_done"] = "双子向日葵已就位。准备迎战！",
		["adventure.puff_intro"] = "夜晚没有天降阳光，小喷菇可以免费种植。",
		["adventure.puff_stack"] = "同一格可以种三株小喷菇。",
		["adventure.puff_fuse"] = "一株向日葵可以把三株小喷菇一起变成阳光菇。",
		["adventure.puff_done"] = "准备防守，记得收集阳光菇产出的阳光。",
		["adventure.gift_intro"] = "惊喜礼盒能开出基础植物，也能参与融合。",
		["adventure.gift_fuse"] = "把惊喜礼盒放到演示用的双发射手上。",
		["adventure.gift_ready"] = "准备试试用坚果保护后排。",
		["adventure.gift_defeat"] = "用樱桃坚果挡住樱桃子弹，再击败读报僵尸。",
		["adventure.bucket_intro"] = "有些僵尸的铁桶可以捡起来给植物使用。",
		["adventure.bucket_defeat"] = "用练习卡击败铁桶坚果僵尸，保住它的铁桶。",
		["adventure.bucket_equip"] = "捡起铁桶，再点击豌豆射手或坚果。",
		["adventure.practice_done"] = "练习完成。准备迎战！",
		["adventure.tall_nut_hint"] = "高坚果是升级卡，只能种在坚果上。",
		["adventure.gold_link"] = "用金咖啡豆点一株金花盆上的金玉米投手，费用不超过它的其他金花盆植物也会释放大招。",
		["adventure.gold_done"] = "屋顶的僵尸正在接近。",
		["battle.gold_money"] = "钱币 %d   金咖啡豆 [E]",
		["battle.gold_target"] = "这格植物暂时无法使用金咖啡豆",
		["battle.machine_hint"] = "选择坚果，融合机械碎片",
		["battle.machine_target"] = "碎片可用于坚果或受损的机械坚果",
		["battle.bucket_hint"] = "选择豌豆射手、坚果等可以融合铁桶的植物",
		["battle.bucket_target"] = "这里的植物无法使用铁桶",
		["battle.helmet_hint"] = "点击高坚果等可融合橄榄帽的植物",
		["battle.helmet_target"] = "这里的植物无法使用橄榄帽",
		["battle.ladder_hint"] = "用回收的扶梯修补铁桶坚果等植物",
		["battle.ladder_target"] = "这里的植物无法用扶梯修补",
		["battle.door_hint"] = "用回收的铁门修补铁桶坚果等植物",
		["battle.door_target"] = "这里的植物无法用铁门修补",
		["battle.jackbox_hint"] = "选择磁性南瓜或磁性杨桃使用玩偶匣",
		["battle.jackbox_target"] = "这里的植物无法使用玩偶匣",
		["battle.pickaxe_hint"] = "选择磁性南瓜或磁性杨桃使用矿工镐",
		["battle.pickaxe_target"] = "这里的植物无法使用矿工镐",
		["adventure.save_failed"] = "进度保存失败",
		["adventure.save_retry"] = "重试保存",

		["settings.title"] = "设置",
		["settings.section.language"] = "语言与字体",
		["settings.section.audio"] = "音频",
		["settings.section.links"] = "相关链接",
		["settings.link.source"] = "源码 %s",
		["settings.link.engine"] = "引擎 %s",
		["settings.link.wiki"] = "致谢 %s",
		["settings.language"] = "界面语言",
		["settings.music"] = "音乐音量",
		["settings.sfx"] = "音效音量",
		["settings.mute"] = "静音",
		["settings.adventure_dave"] = "二周目起戴夫选卡",
		["settings.auto_sun"] = "自动拾取阳光",
		["settings.on"] = "开",
		["settings.off"] = "关",
		["settings.font"] = "字体：%s",
		["settings.font_system"] = "系统字体",
		["settings.font_bundled"] = "内置字体",
		["settings.back"] = "返回",
		["settings.quit"] = "退出游戏",
		-- 存档：清进度保留设置（见 src/save.lua 的 clear_progress）
		["settings.save"] = "存档",
		["settings.save.desc"] = "清空进度，保留设置",
		["settings.save.clear"] = "清除进度",
		["settings.save.confirm"] = "确认清除？",
		["settings.save.done"] = "已清除",
		["settings.hint"] = "ESC 返回 · 改动立即生效",
		["settings.lang.zh"] = "简体中文",
		["settings.lang.en"] = "English",
		["settings.volume"] = "%d%%",

		["progress.preparing"] = "正在准备资源",
		["progress.hint"] = "首次进入会把本关素材下载到本地，之后是秒开",
		["progress.count"] = "%d / %d 个文件",
		["progress.tip1"] = "小贴士：向日葵是经济的起点，先种两棵再考虑输出",
		["progress.tip2"] = "小贴士：坚果墙替射手挡下成排的僵尸",
		["progress.tip3"] = "小贴士：樱桃炸弹可以清掉一整片",
		["progress.tip4"] = "小贴士：寒冰射手让僵尸走得更慢",
	},
	en = {
		["app.title"] = "Plants vs. Zombies",
		["app.subtitle"] = "Adventure · Plant Fusion · I, Zombie",
		["app.meta"] = "SOLUNA · LUA PORT",
		["menu.adventure"] = "Adventure",
		["menu.continue"] = "Continue",
		["menu.settings"] = "Settings",
		["menu.almanac"] = "Almanac",
		["menu.shop"] = "Shop",
		["menu.garden"] = "Zen Garden",
		["menu.achievements"] = "Achievements",
		["menu.match"] = "Co-op",
		["menu.no_record"] = "No save yet — pick a level first",
		["meta.back"] = "Back",
		["meta.coins"] = "Coins %d",
		["meta.empty"] = "Nothing here",
		["almanac.plants"] = "Plants",
		["almanac.zombies"] = "Zombies",
		["almanac.all"] = "All",
		["almanac.filter"] = "Filter: %s",
		["almanac.loading"] = "Preparing the almanac",
		["almanac.count"] = "%d entries",
		["almanac.back_to_units"] = "Back to list",
		["almanac.overview"] = "Overview",
		["almanac.obtain"] = "How to obtain",
		["almanac.combine"] = "What it makes",
		["almanac.upgrade"] = "In-game upgrade",
		["almanac.reference"] = "Fusion reference",
		["almanac.ordered"] = "Ordered · Fusion reference",
		["almanac.no_recipes"] = "No recipes listed",
		["almanac.hp"] = "%s health",
		["almanac.hp_total"] = "%s total HP",
		["almanac.armor"] = "First armor %s · Second armor %s",
		["almanac.cooldown"] = "%s s recharge",
		["almanac.cost"] = "%s sun",
		["almanac.gain"] = "Gain %s sun",
		["almanac.iz_cost"] = "I, Zombie · %s sun",
		["almanac.speed"] = "%s tiles/s",
		["almanac.attack"] = "%s base damage",
		["almanac.attack_interval"] = "%s s attack interval",
		["almanac.production"] = "%s s per batch · %s sun",
		["almanac.environment"] = "Environment · %s",
		["almanac.target"] = "Targeting · %s",
		["almanac.area"] = "Damage area · %s",
		["almanac.resist"] = "Resistances · %s",
		["almanac.special_damage"] = "Special damage · %s",
		["almanac.aliases"] = "Also known as · %s",
		["almanac.adventure_starter"] = "Available at the start of Adventure",
		["almanac.adventure_reward"] = "Unlocks after Adventure level %d",
		["almanac.water_form"] = "Water form · %s",
		["almanac.usePlant"] = "This plant is in the deck",
		["almanac.prePlant"] = "This plant starts on the board",
		["almanac.izPlants"] = "This plant is in the opposing lineup",
		["almanac.izZombies"] = "This zombie is playable",
		["almanac.zombiesToAppear"] = "This zombie can appear in waves",
		["almanac.play"] = "Play level",
		["almanac.facet.输出"] = "Damage",
		["almanac.facet.生产"] = "Producer",
		["almanac.facet.控制"] = "Control",
		["almanac.facet.防御"] = "Defense",
		["almanac.facet.辅助"] = "Support",
		["almanac.facet.爆发"] = "Burst",
		["almanac.facet.一级植物"] = "Tier I",
		["almanac.facet.二级植物"] = "Tier II",
		["almanac.facet.超级植物"] = "Super plant",
		["almanac.facet.究极植物"] = "Ultimate plant",
		["almanac.facet.巨型植物"] = "Giant plant",
		["almanac.facet.塔防植物"] = "Tower defense",
		["almanac.facet.衍生植物"] = "Derived plant",
		["almanac.facet.基础植物"] = "Basic plant",
		["almanac.facet.融合植物"] = "Fused plant",
		["almanac.facet.普通僵尸"] = "Common zombie",
		["almanac.facet.防具僵尸"] = "Armored zombie",
		["almanac.facet.武器僵尸"] = "Armed zombie",
		["almanac.facet.机械僵尸"] = "Mechanical zombie",
		["almanac.facet.原型僵尸"] = "Base zombie",
		["almanac.facet.融合僵尸"] = "Fused zombie",
		["almanac.facet.精英僵尸"] = "Elite zombie",
		["almanac.facet.旅行僵尸"] = "Travel zombie",
		["almanac.facet.地面"] = "Ground",
		["almanac.facet.草坪"] = "Lawn",
		["almanac.facet.水路"] = "Water",
		["almanac.facet.空中"] = "Air",
		["almanac.facet.普通品质"] = "Common",
		["almanac.facet.稀有品质"] = "Rare",
		["almanac.facet.超级品质"] = "Super",
		["almanac.facet.弱究极品质"] = "Lesser ultimate",
		["almanac.facet.强究极品质"] = "Greater ultimate",
		["shop.buy"] = "Buy",
		["shop.owned"] = "Owned %d",
		["garden.water"] = "Water",
		["garden.fertilize"] = "Fertilize",
		["garden.weed"] = "Weed",
		["garden.harvest"] = "Harvest",
		["garden.full"] = "Ripe",
		["garden.weed_mark"] = "Weed",
		["achievements.claim"] = "Claim",
		["achievements.claimed"] = "Claimed",
		["achievements.locked"] = "Locked",
		["achievements.unlocked"] = "Achievement unlocked: %s",
		["achievements.reward"] = "Reward +%d coins",
		["achievements.coins"] = "%d coins",
		["match.title"] = "Co-op",
		["match.room"] = "Room code",
		["match.connect"] = "Connect",
		["match.cancel"] = "Disconnect",
		["match.input"] = "Enter a 4-character room code",
		["match.connecting"] = "Connecting...",
		["match.waiting"] = "Waiting for peer...",
		["match.started"] = "Starting — entering battle...",
		["match.peer_left"] = "Peer left the room",
		["match.hint"] = "Two players with the same code share one game: sun is shared, each tends their own half.",
		["match.server"] = "Server %s",
		["match.error"] = "Connection failed",
		["menu.stats"] = "Adventure · Run %d · Level %d",
		["menu.footer"] = "assets / data snapshot · build pipeline · system fonts",
		["menu.kicker"] = "A patch of green. A pocketful of sunshine.",
		["menu.keep"] = "Keep your patch.",
		["menu.mischief"] = "Make a little mischief",
		["menu.turf"] = "Home turf",

		["levels.title"] = "Featured Challenges",
		["levels.stats"] = "%d / %d cleared",
		["levels.tab.plants"] = "Plant Challenges",
		["levels.tab.iz"] = "I, Zombie",
		["levels.back"] = "Back",
		["levels.cleared"] = "Cleared",
		["levels.settings"] = "Settings",
		["challenge.1034"] = "Take cards from the belt. Slow zombies with Snow Peas so Repeaters can keep firing.",
		["challenge.1021"] = "Add Wall-nuts to the starting Puff-shroom line, then practice planting Puff-shrooms together.",
		["challenge.1288"] = "Build up firepower from the belt and send peas through Torchwoods.",
		["challenge.1172"] = "Use Garlic to turn zombies into adjacent lanes and concentrate Fume-shroom fire.",
		["challenge.1313"] = "Use Lily Pads to support land plants and Kelp Nuts against water enemies.",
		["challenge.1203"] = "Use Lily Pads and Flower Pots for water and roof tiles, and lob kernels over the front line.",
		["challenge.1206"] = "Position Nut Umbrellas where they can protect your plants from projectiles.",
		["challenge.1369"] = "Use Wall-nuts to hold armored foes while Kernel-pults and Melon-pults fire from behind.",
		["challenge.101.title"] = "Earn Sun First",
		["challenge.101"] = "Eat Sunflowers to refill your sun, then vault over the front line.",
		["challenge.404.title"] = "Air Assault",
		["challenge.404"] = "Compare regular and armored Balloons, and try to avoid Cactus fire.",
		["challenge.417.title"] = "Land and Water",
		["challenge.417"] = "Send Dolphins down water lanes and use Diggers or the land submarine on dry lanes.",
		["challenge.503.title"] = "Roof Detours",
		["challenge.503"] = "Watch how Garlic redirects zombies, then change where you place them.",
		["battle.back_almanac"] = "Back to Almanac",
		["levels.empty"] = "Nothing here",

		["battle.pause"] = "Pause",
		["battle.resume"] = "Resume",
		["battle.glove_hint"] = "Click a plant, then a target tile",
		["battle.fertilizer"] = "Fertilizer",
		["battle.hammer"] = "Hammer [4]",
		["battle.hammer_time"] = "Hammer %ds",
		["battle.hammer_wait"] = "Hammer recharging",
		["battle.fertilizer_hint"] = "Click a tile with plants to fertilize",
		["battle.fertilizer_wait"] = "Fertilizer is replenishing",
		["battle.fertilizer_target"] = "No plant on this tile can use fertilizer",
		["battle.tips_page"] = "Click %d/%d",
		["battle.tips_close"] = "Click to close",
		["battle.tips_title"] = "Level tips",
		["battle.paused"] = "Paused",
		["battle.pause_hint"] = "ESC resume · R restart",
		["battle.restart"] = "Restart",
		["battle.quit"] = "Quit Battle",
		["battle.win"] = "Victory!",
		["battle.win_sub"] = "The lawn is safe",
		["battle.lose"] = "The zombies ate your brain",
		["battle.lose_sub"] = "No mowers left",
		["battle.result_hint"] = "R restart · ESC back",
		["battle.next"] = "Next",
		["battle.retry"] = "Retry",
		["battle.back_select"] = "Back to levels",
		["battle.match_back"] = "Back to co-op",
		["battle.wave"] = "Wave %d / %d",
		["battle.iz_status"] = "Brains %d/%d · %d left",
		["battle.ready"] = "Ready...",
		["battle.set"] = "Set...",
		["battle.go"] = "Plant!",
		["adventure.stage"] = "Adventure · Level %d",
		["adventure.round"] = "Run %d",
		["adventure.next_round"] = "Next run",
		["adventure.dave_choose"] = "Dave picked seven main cards. Choose up to three more.",
		["adventure.dave_locked"] = "Dave’s cards are locked",
		["adventure.dave_card"] = "Dave %d",
		["adventure.choose"] = "Choose the plants to bring",
		["adventure.card_count"] = "%d / %d selected",
		["adventure.card_limit"] = "Bring up to %d cards",
		["adventure.main"] = "Main · %d sun",
		["adventure.secondary"] = "Extra · %d sun",
		["adventure.main_compact"] = "Main %d",
		["adventure.secondary_compact"] = "Extra %d",
		["adventure.secondary_badge"] = "2nd",
		["adventure.requires_plant"] = "Bring %s for this level",
		["adventure.plant_first"] = "Plant %s",
		["adventure.move_first"] = "Move a plant first",
		["adventure.need_main"] = "Choose the main card first",
		["adventure.need_card"] = "Choose at least one plant card",
		["adventure.start"] = "Start battle",
		["adventure.back"] = "Back to menu",
		["adventure.reselect"] = "Choose cards again",
		["adventure.claim"] = "Claim and continue",
		["adventure.reward"] = "Reward · %s",
		["adventure.reward_separator"] = ", ",
		["adventure.glove_reward"] = "Reward · Glove",
		["adventure.fertilizer_reward"] = "Reward · Fertilizer",
		["adventure.hammer_reward"] = "Reward · Hammer",
		["adventure.freeze_lesson"] = "Watch the ice plants build up freeze points. Ice peas deal four times as much damage to a frozen zombie.",
		["adventure.freeze_intro"] = "Ice plants build up freeze points when they attack.",
		["adventure.freeze_resistance"] = "Each time a zombie freezes, it takes more freeze points to freeze it again.",
		["adventure.fertilizer_intro"] = "Fertilizer bags now appear near the upper-left corner of the lawn.",
		["adventure.fertilizer_growth"] = "Fertilizer makes a Sun-shroom grow faster.",
		["adventure.fertilizer_chew"] = "Fertilizer also shortens a Chomper's digestion time.",
		["adventure.fertilizer_phase"] = "Try using fertilizer to move a plant to its next stage.",
		["adventure.fertilizer_upgrade"] = "Pick up the fertilizer bag, then click the practice Wall-nut.",
		["adventure.fertilizer_upgrade_done"] = "The Wall-nut grew into a Tall-nut. Some plants can be upgraded with fertilizer.",
		["adventure.fertilizer_heal"] = "Use fertilizer on the injured Chomp-nut to restore its toughness.",
		["adventure.fertilizer_heal_done"] = "The Chomp-nut is back to full toughness.",
		["adventure.night_lesson_done"] = "The first wave is on its way. Get your defenses ready.",
		["adventure.doom_lesson"] = "Combine a Fume-shroom and a Doom-shroom on one tile. Click the resulting Soot-shroom to hit zombies ahead in its lane. It reloads in 30 seconds.",
		["adventure.helmet_lesson"] = "A Football Tall-nut Zombie drops its helmet when weakened. Pick it up, then click a Tall-nut to give it the armor.",
		["adventure.gloom_lesson"] = "Use a Gloom-shroom card on a Fume-shroom. The upgraded plant sprays nearby zombies four times per attack.",
		["adventure.pool_lesson"] = "Plant a Lily Pad in the water, then place a land plant such as a Sunflower on it. A dyed pad periodically tries to grow its plant on the same tile.",
		["adventure.kelp_intro"] = "Threepeater Kelp slows zombies in the water with its kelp shots.",
		["adventure.kelp_lesson"] = "Watch the Zombarine's health. Kelp shots stack and deal percentage damage after repeated hits.",
		["adventure.kelp_lesson_end"] = "The Zombarine has sunk. Get ready for the first wave.",
		["adventure.heat_intro"] = "Watch what happens when zombies step on Scorchweed and Spikeweed.",
		["adventure.heat_damage"] = "Scorchweed enflames zombies. Enflamed zombies take 50% more damage.",
		["adventure.heat_spread"] = "An enflamed zombie deals 100 damage and spreads Enflamed to nearby zombies on death.",
		["adventure.spikerock_lesson"] = "Plant Spikeweed, then upgrade it with a Spikerock card.",
		["adventure.sun_sea_lesson"] = "Add a Sunflower to a Sea-shroom. The Sunset-shroom produces more sun as it grows.",
		["adventure.lumos_fog"] = "Fog covers the right side of the lawn. Plant a Plantern to clear fog nearby.",
		["adventure.lumos_light"] = "Plantern also provides a light bonus to certain plants.",
		["adventure.lumos_radius"] = "Plantern adds one level of light to each tile in the 3-by-3 area around it.",
		["adventure.lumos_fusion"] = "Fuse Plantern and Cactus. At light level 1, a spike can hit three zombies.",
		["adventure.lumos_compare"] = "At light level 3, spikes pierce all targets and deal double damage.",
		["adventure.lumos_end"] = "The first wave arrives in five seconds. Use Cactus to shoot down Balloon Zombies.",
		["adventure.hammer_lesson"] = "Press 4 or click Hammer, then click the lawn. A hit starts a 60-second cooldown.",
		["adventure.magnet_intro"] = "Watch how magnetic plants on the lawn form groups.",
		["adventure.magnet_neighbors"] = "White lines link magnetic plants in neighboring tiles, including diagonals.",
		["adventure.magnet_chain"] = "Sea Magnets can extend a link across the water.",
		["adventure.magnet_group"] = "The magnetic Starfruit join the group on the left through the chain.",
		["adventure.magnet_split"] = "The two plants on the right are farther away and form their own group.",
		["adventure.magnet_join"] = "Place Sea Magnets in the gap to connect the two groups.",
		["adventure.magnet_end"] = "Magnetic links strengthen some plants. Get ready for the first wave!",
		["adventure.gold_intro"] = "Marigolds produce coins. Spend coins to upgrade silver plants.",
		["adventure.gold_lesson"] = "Click Gold Coffee or press E, then click the Silver Cabbage. The upgrade costs 1000 coins and triggers a special attack.",
		["adventure.gold_upgrade"] = "Gold Coffee also triggers special attacks on gold plants. Spending coins grants sun.",
		["adventure.pea_plant_sun"] = "Plant a Sunflower on the lawn.",
		["adventure.pea_fuse_sun"] = "Select Peashooter and place it on the Sunflower to fuse them.",
		["adventure.pea_practice"] = "Use the practice cards above to fuse Peashooters into a Gatling Pea.",
		["adventure.fusion_targets"] = "When you select a seed packet, compatible fusion tiles light up.",
		["adventure.nut_fusion"] = "Plant a Sunflower on a damaged Wall-nut to make a Solar-nut with full health.",
		["adventure.glove_intro"] = "The Glove is unlocked. Use it to rearrange plants on the lawn.",
		["adventure.glove_move"] = "Use the Glove to move a plant to an empty tile or onto a compatible plant to fuse them.",
		["adventure.glove_practice"] = "Use the Glove to move the practice Twin Sunflower to the left half of the lawn.",
		["adventure.glove_done"] = "The Twin Sunflower is in place. Get ready for the first wave!",
		["adventure.puff_intro"] = "Sun does not fall at night. Puff-shrooms are free to plant.",
		["adventure.puff_stack"] = "A single tile can hold three Puff-shrooms.",
		["adventure.puff_fuse"] = "One Sunflower can turn all three Puff-shrooms into Sun-shrooms.",
		["adventure.puff_done"] = "Prepare your defenses and collect the sun your Sun-shrooms produce.",
		["adventure.gift_intro"] = "Giftboxes reveal basic plants or fuse with plants on the lawn.",
		["adventure.gift_fuse"] = "Place a Giftbox on the practice Repeater.",
		["adventure.gift_ready"] = "Get ready to protect your back line with a nut.",
		["adventure.gift_defeat"] = "Block cherry shots with a Cherry-nut and defeat the Newspaper Zombie.",
		["adventure.bucket_intro"] = "You can pick up some zombie buckets and give them to plants.",
		["adventure.bucket_defeat"] = "Defeat the Buck-nut Zombie with the practice cards and keep its bucket intact.",
		["adventure.bucket_equip"] = "Pick up the bucket, then click a Peashooter or Wall-nut.",
		["adventure.practice_done"] = "Practice complete. Get ready for the first wave!",
		["adventure.tall_nut_hint"] = "Tall-nuts are upgrade cards. Plant them on Wall-nuts.",
		["adventure.gold_link"] = "Use Gold Coffee on a Gold Kernel in a Gold Pot. Plants in other Gold Pots fire too if their special attacks cost the same or less.",
		["adventure.gold_done"] = "Zombies are approaching the roof.",
		["battle.gold_money"] = "Coins %d   Gold Coffee [E]",
		["battle.gold_target"] = "Gold Coffee is unavailable on this tile",
		["battle.machine_hint"] = "Select a Wall-nut to fuse the fragment",
		["battle.machine_target"] = "Use on a Wall-nut or a damaged Machine-nut",
		["battle.bucket_hint"] = "Select a compatible plant, such as a Peashooter or Wall-nut",
		["battle.bucket_target"] = "Plants here cannot use the bucket",
		["battle.helmet_hint"] = "Select a compatible plant, such as a Tall-nut",
		["battle.helmet_target"] = "Plants here cannot use the helmet",
		["battle.ladder_hint"] = "Use the recovered ladder to repair an Iron-nut or another compatible plant",
		["battle.ladder_target"] = "Plants here cannot be repaired with the ladder",
		["battle.door_hint"] = "Use the recovered screen door to repair an Iron-nut or another compatible plant",
		["battle.door_target"] = "Plants here cannot be repaired with the screen door",
		["battle.jackbox_hint"] = "Use the jack-in-the-box on a magnetic pumpkin or starfruit",
		["battle.jackbox_target"] = "Plants here cannot use the jack-in-the-box",
		["battle.pickaxe_hint"] = "Use the pickaxe on a magnetic pumpkin or starfruit",
		["battle.pickaxe_target"] = "Plants here cannot use the pickaxe",
		["adventure.save_failed"] = "Could not save progress",
		["adventure.save_retry"] = "Retry saving",

		["settings.title"] = "Settings",
		["settings.section.language"] = "Language & Font",
		["settings.section.audio"] = "Audio",
		["settings.section.links"] = "Links",
		["settings.link.source"] = "Source %s",
		["settings.link.engine"] = "Engine %s",
		["settings.link.wiki"] = "Thanks %s",
		["settings.language"] = "Language",
		["settings.music"] = "Music volume",
		["settings.sfx"] = "Sound effects",
		["settings.mute"] = "Mute",
		["settings.adventure_dave"] = "Dave’s picks on repeat runs",
		["settings.auto_sun"] = "Auto-collect sun",
		["settings.on"] = "On",
		["settings.off"] = "Off",
		["settings.font"] = "Font: %s",
		["settings.font_system"] = "system",
		["settings.font_bundled"] = "bundled",
		["settings.back"] = "Back",
		["settings.quit"] = "Quit Game",
		["settings.save"] = "Save data",
		["settings.save.desc"] = "Reset progress, keep settings",
		["settings.save.clear"] = "Reset progress",
		["settings.save.confirm"] = "Confirm?",
		["settings.save.done"] = "Cleared",
		["settings.hint"] = "ESC back · changes apply immediately",
		["settings.lang.zh"] = "简体中文",
		["settings.lang.en"] = "English",
		["settings.volume"] = "%d%%",

		["progress.preparing"] = "Preparing assets",
		["progress.hint"] = "This level's art is downloaded once, then cached for instant start",
		["progress.count"] = "%d / %d files",
		["progress.tip1"] = "Tip: sunflowers are your economy — plant two before damage",
		["progress.tip2"] = "Tip: a wall-nut soaks a whole row of zombies",
		["progress.tip3"] = "Tip: a cherry bomb clears a whole patch",
		["progress.tip4"] = "Tip: snow peas slow zombies down",
	},
}

-- 场景 key → 英文标签（中文标签来自 gen/data/scenes.lua）
local SCENE_EN = {
	Day = "Lawn (Day)",
	Day_6 = "Lawn (Day, 6 rows)",
	Night = "Lawn (Night)",
	Night_6 = "Lawn (Night, 6 rows)",
	NightRoof = "Roof (Night)",
	Pool = "Pool",
	NightPool = "Pool (Night)",
	ReversalPool = "Pool (Reversed)",
	BigPool = "Big Pool",
	RoofPool_night = "Roof Pool (Night)",
	River = "River",
	Roof = "Roof",
	Travel_roof = "Travel Roof",
	Travel_roof_dusk = "Travel Roof (Dusk)",
	Travel_roof_night = "Travel Roof (Night)",
	IZDay = "Day (I, Zombie)",
	TreasureBeach = "Treasure Beach",
	NormalBeach = "Beach",
	MidMap = "Mid Map",
	LavaBeach = "Lava Beach",
}

-- 代码里直接返回的中文短句（World 的失败原因、资源门控标签）→ 英文。
-- 只在 en 下替换；未知字符串原样返回，避免把玩家数据当文案翻译。
local AUTO_EN = {
	["正在准备本关资源"] = "Preparing this level",
	["正在准备关卡列表"] = "Preparing level list",
	["正在准备资源"] = "Preparing assets",
	["未知僵尸"] = "Unknown zombie",
	["请选择行"] = "Pick a row",
	["超出 Lawn"] = "Out of the lawn",
	["只能放在红线右侧"] = "Must be right of the red line",
	["冷却中"] = "Cooling down",
	["阳光不足"] = "Not enough sun",
	["未知植物"] = "Unknown plant",
	["请选择草坪"] = "Pick a tile",
	["这里有植物了"] = "Tile occupied",
	["水里需要睡莲"] = "Needs a Lily Pad in water",
	["只能种在水里"] = "Only plantable in water",
	["传送带上没有这张卡"] = "Card not on the conveyor",
	["没有携带这张卡"] = "Card not in this deck",
	["金币不足"] = "Not enough coins",
	["花盆已被占用"] = "Pot already occupied",
	["空花盆"] = "Empty pot",
	["没有肥料"] = "No fertilizer",
	["没有除草剂"] = "No herbicide",
	["没有杂草"] = "No weed here",
	["先除草"] = "Remove the weed first",
	["还没成熟"] = "Not ripe yet",
	["先清除墓碑"] = "Clear the grave first",
	["弹坑不能种植"] = "Cannot plant in a crater",
	["冰道不能种植"] = "Cannot plant on ice",
	["只能种在墓碑上"] = "Only plantable on a grave",
	["升级植物层不一致"] = "Upgrade layer mismatch",
	["需要相邻的空格"] = "Needs an adjacent empty tile",
	["手套冷却中"] = "Glove is cooling down",
	["这里没有植物"] = "No plant here",
	["毁灭睡莲不能铲除"] = "Doom Pads cannot be shoveled",
	["毁灭睡莲不能移动"] = "Doom Pads cannot be moved",
	["占两格的植物不能移动"] = "Two-tile plants cannot be moved",
	["已经在目标格"] = "Already on that tile",
	["目标格是升级底座，请直接种植升级"] = "Target is an upgrade base — plant the upgrade directly",
	["你的半场在左半边"] = "Your half is the left side",
	["你的半场在右半边"] = "Your half is the right side",
	["你的半场在上半边"] = "Your half is the top half",
	["你的半场在下半边"] = "Your half is the bottom half",
}

local units
-- 预览/测试用：不落盘时只改内存，M.lang() 优先用它。
local override

local function unit_table()
	if units ~= nil then
		return units or nil
	end
	local ok, data = pcall(require, "gen.data.units")
	units = (ok and type(data) == "table") and data or false
	return units or nil
end

local function normalize(lang)
	if SUPPORTED[lang] then
		return lang
	end
	return "zh"
end

function M.lang()
	return override or normalize(Save.get("lang", "zh"))
end

-- 取文案；带参数时按 string.format 展开，格式串写错就退回原文。
function M.t(key, ...)
	local dict = DICT[M.lang()] or DICT.zh
	local s = dict[key] or DICT.zh[key] or key
	if select("#", ...) > 0 then
		local ok, out = pcall(string.format, s, ...)
		if ok then
			return out
		end
	end
	return s
end

-- persist=false 只改内存（测试/预览用）；设置页切换语言默认落盘。
function M.set_lang(lang, persist)
	lang = normalize(lang)
	if persist == false then
		override = lang
	else
		override = nil
		Save.set("lang", lang)
	end
	return lang
end

function M.toggle(persist)
	return M.set_lang(M.lang() == "zh" and "en" or "zh", persist)
end

-- 植物/僵尸名：中文取 Rules 的 fallback，英文取 gen/data/units.lua 的 en 字段。
function M.unit_name(kind, fallback)
	if M.lang() ~= "en" then
		return fallback
	end
	local data = unit_table()
	if not data then
		return fallback
	end
	local unit = (data.plants and data.plants[kind]) or (data.zombies and data.zombies[kind])
	if not unit then
		return fallback
	end
	local en = unit.en
	if type(en) == "string" and en ~= "" then
		return en
	end
	return unit.name or fallback
end

function M.scene_label(key, fallback)
	if M.lang() == "en" then
		return SCENE_EN[key] or fallback or key
	end
	return fallback or key
end

-- 关卡名：中文保留客户端原名；英文优先用植物表里的 en（植物挑战关），
-- IZ 则按文件名还原成「Chapter N · 1-1 / 1-3 Tutorial」。
local plant_names
local function plant_name_map()
	if plant_names ~= nil then
		return plant_names
	end
	plant_names = {}
	local data = unit_table()
	for _, unit in pairs((data and data.plants) or {}) do
		if type(unit.name) == "string" and type(unit.en) == "string" and unit.en ~= "" then
			plant_names[unit.name] = unit.en
		end
	end
	return plant_names
end

function M.level_name(stage)
	local name = (stage and (stage.name or stage.file)) or ""
	if M.lang() ~= "en" then
		return name
	end
	if stage and stage.kind == "level" then
		local map = plant_name_map()
		local en = map[name] or map[(name:gsub("4\\.1$", ""))]
		return en or name
	end
	if stage and stage.kind == "customIZ" then
		local ch, rest = (stage.file or ""):match("^%d+CustomIZ(%d+)(.*)%.txt$")
		if ch then
			ch = tonumber(ch)
			rest = rest or ""
			-- `101CustomIZ1_光茵荏苒` 是章节封面；`102CustomIZ1-1` 是小关。
			-- 文件名里的章节号就是小关号的第一段（1-1 / 1-5-1），不要剥掉。
			if rest:match("^_") or rest == "" then
				return ("Chapter %d"):format(ch)
			end
			if rest:match("^%-") then
				local tutorial = rest:find("教程", 1, true) ~= nil
				local num = ch .. (rest:gsub("教程.*$", ""))
				return ("Chapter %d · %s%s"):format(ch, num, tutorial and " Tutorial" or "")
			end
			return ("Chapter %d"):format(ch)
		end
	end
	return name
end

function M.auto(text)
	if type(text) ~= "string" or M.lang() ~= "en" then
		return text
	end
	return AUTO_EN[text] or text
end

-- 测试用
function M.reset()
	units = nil
	plant_names = nil
	override = nil
end

return M
