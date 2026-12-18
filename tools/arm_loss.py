"""僵尸掉臂（loseHand）的部件隐藏与骨茬上臂替换规则。

原版客户端 Zombie.BodyTakeDamage 在扣除本体韧性后检查：尚未掉臂、本体
严格低于最大本体的 2/3，且没有二类护甲（theSecondArmor == null）时，置
loseHand=true 并触发一次掉臂表现。表现不是独立的动画状态：

  * tag 为 ZombieHand 的外臂下段与手掌（outerarm_lower / outerarm_hand）被隐藏/销毁；
  * tag 为 ZombieArmUpper 的外臂上段换成带骨茬的 upper2 贴图。

APK 里部分雪地/融合变体把 upper2 预置成上半臂下 active=false 的子节点
（*_1 / *2 / upper2_1）；普通、路障、铁桶、旗帜、铁门等共用 prefab 没有这个子节点，
原版运行时按资源换图，所以这里给它们补上贴图兜底。规则同时供两条管线使用：

  * atlas_plan.py：把替换贴图算进该骨架的部件闭包与流式分包；
  * export_rig.py：把替换贴图写进 sprites 表，并在 gen/rigs 里输出 arm_loss。
"""

# prefab 里找不到现成备件节点时，按原外臂上段贴图查骨茬贴图。
# 23428 普通/路障/铁桶/旗帜/铁门/坚果等共用外臂；24269 是雪地普僵/雪桶/雪加特林。
# 其余几组特殊变体的备件不在 prefab 里，贴图按原版 ChangeArmSpirte 的
# Resources 路径从 APK 补进了 assets/anim-parts（见 docs/fusion-4.1-runtime.md）。
UPPER_SPARES = {
	23428: 11706,	# Zombie_outerarm_upper -> Zombie_outerarm_upper2
	24269: 18686,	# 雪地 Zombie_outerarm_upper -> Zombie_outerarm_upper2
	21114: 14799,	# Jackson 外臂上段 -> Zombie_Jackson_outerarm_upper2
	11005: 15908,	# 潜水僵尸外臂上段 -> Zombie_snorkle_outerarm_upper2
	17274: 15655,	# 海豚骑士外臂上段 -> Zombie_dolphinrider_outerarm_upper2
	20300: 9301,	# 雪地海豚骑士外臂上段（38x36 缩 0.74）-> upper2
	20337: 8067,	# 豌豆海豚僵尸外臂上段（38x36 缩 0.74）-> upper2
	11098: 14064,	# 气球/铁桶气球外臂上段 -> Zombie_balloon_outerarm_upper2
	20829: 16477,	# 撑杆跳僵尸外臂上段 -> Zombie_polevaulter_outerarm_upper2
	17939: 8929,	# 小鬼外臂上段 -> Zombie_imp_arm1_bone（prefab 里现成的骨茬子节点）
}

# prefab 预置的备件节点命名：*_1（雪地/黑曜石/矿工/雪人）、*2（梯子/舞者/纸僵尸）、
# *_2、*2_1（超级跳跳）。
_SPARE_SUFFIXES = ("_1", "2", "_2", "2_1")

# 整条左臂都挂 ZombieHand（20007）标签的橄榄球僵尸：只隐藏，不换上臂骨茬。
_FOOTBALL_HIDE = {
	"FootballZombie", "GatlingFootballZombie", "TallNutFootballZombie",
	"YellowFootbal", "FootballDolphin",
}

# 小丑僵尸的 ZombieArmUpper 标签挂在 outerarm_lower 上，原版覆盖的贴图是 lower2。
_JACKBOX_REPLACE = {
	"JackboxZombie": {12799: 16175},
	"SuperJackboxZombie": {12799: 16175},
}


def _is_spare(name):
	return name.endswith(_SPARE_SUFFIXES)


def arm_loss(rig):
	"""返回该骨架的掉臂规则，不适用时返回 None。

	结构：{"hide": [部件下标 1-based...], "replace": {旧 spriteId: 新 spriteId}}。
	"""
	parts = rig.get("parts") or []
	entity = rig.get("entity") or ""

	if entity in _JACKBOX_REPLACE:
		return {"hide": [], "replace": dict(_JACKBOX_REPLACE[entity])}

	if entity in _FOOTBALL_HIDE:
		hide = []
		for i, part in enumerate(parts, 1):
			if "football_leftarm" in (part.get("name") or "").lower():
				hide.append(i)
		if hide:
			return {"hide": hide, "replace": {}}
		return None

	upper_index = None
	upper = None
	for i, part in enumerate(parts, 1):
		name = part.get("name") or ""
		low = name.lower()
		# 普通外臂走 outerarm_upper；纸僵尸的左臂叫 paper_leftarm_upper，
		# 同样挂 ZombieArmUpper 标签（右臂和橄榄球左臂不是）。
		is_upper = "upper" in low and (
			"outerarm" in low or ("leftarm" in low and "paper" in low))
		if not is_upper:
			continue
		sid = int(part.get("spriteId") or 0)
		if sid <= 0:
			continue
		if _is_spare(name):
			continue
		upper_index, upper = i, part
		break
	if upper is None:
		return None

	base = upper.get("name") or ""
	old = int(upper.get("spriteId") or 0)
	spare = None
	for i, part in enumerate(parts, 1):
		if i == upper_index:
			continue
		name = part.get("name") or ""
		sid = int(part.get("spriteId") or 0)
		# 备件节点在 prefab 里默认关闭，只取 inactive 的那一份，避免把正在显示的
		# 部件（如跳跳的 upper2_1）误认成断臂替换。
		if sid <= 0 or part.get("active", True) is not False:
			continue
		if name == base + "_1" or name == base + "2" or name == base + "_2" \
				or name == base + "2_1" or (name.startswith(base) and "upper2" in name):
			spare = sid
			break
	if spare is None:
		spare = UPPER_SPARES.get(old)
	if not spare:
		return None

	hide = []
	for i, part in enumerate(parts, 1):
		low = (part.get("name") or "").lower()
		if "paper" in low:
			# 纸僵尸的 ZombieHand 标签挂在左臂下段与 hands3。
			if "leftarm_lower" in low or "hands3" in low:
				hide.append(i)
		elif "outerarm" in low and ("lower" in low or "hand" in low):
			hide.append(i)
	return {"hide": hide, "replace": {old: spare}}
