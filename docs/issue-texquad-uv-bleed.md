# 图集 sprite 边缘出现半透明暗边

pin `cf34d9f`，macOS / Metal。

图集打包后的 sprite 在缩放不等于 1（或落在亚像素位置）时，四周会出现一圈半透明边，放大后是包围 sprite 的细框；1:1 像素对齐时没有。
32×32 白色方块放大 6 倍，四边最外三行由内向外是 211 / 136 / 83，内部 255。
四边都暗：越界那一格通常落在打包预留的空格上（透明），图集边界处的 sprite 则是 REPEAT 绕回对侧的空边缘。

## 原因

uv 映射本身是对的：

```glsl
uv = (uv_base + uv_offset) * texsize;
```

1:1 对齐时每个像素的采样点正好在 texel 中心，1px 棋盘格实测是严格的 255 / 0。

问题在边缘：双线性会取 `floor(u - 0.5)` 和 `+1` 两个 texel，采样点落在 `[x, x+0.5)` 或 `[x+w-0.5, x+w)` 时其中一个已在 sprite 外。
放大 n 倍时最外侧约 `n/2` 个屏幕像素都落在这个区间（6 倍时是 3 行，8 倍时是 4 个像素），越界 texel 的权重依次是 `1/2 - 0.5/n`、`1/2 - 1.5/n`、…。

越界时取到什么，由两处决定：

1. `src/spritemgr.c:53-55` 打包时只给右侧和下方预留 1px，左侧/上方没有：

```c
// reserve 1 pixel border
sr->w = (rect->u + 1) & 0xffff;
sr->h = (rect->v + 1) & 0xffff;
```

这 1px 是 `db22d09` 为 `image.c:274` 那句 `reserve border for alpha channel` 加的，意图就是给边缘采样留位置，只是采样侧没有配套处理。

而 `src/service/loader.lua` 的 `S.pack()` 只按 `w × h` 把图 blit 到 `(x, y)`，这块预留由 `image.new` 的 `memset` 保持全透明，不复制边缘像素。
双线性最多只多取 1 个 texel，正好落在这块预留上，所以**相邻 sprite 之间不会串色**——取到的是透明空洞，四边都表现为变暗。

2. `sprite_sampler` 没有设置 wrap（`src/data/settingdefault.dl` 只给了 `max_anisotropy`），而 sokol 的默认值是 `REPEAT`。
所以位于图集左/上边界的 sprite 越界采样会绕到图集**对侧**边缘：那里通常也是空的（同样变暗），图集排满时才取到别的 sprite（串色）。

`test/uv_bleed.game` 里白块在图集 (0, 0)，实测四边都是 3 行渐变：右/下的透明来自预留格，左/上的透明来自 repeat 绕回的空边缘。
串色只在图集边界上、且对侧边缘已被占用时出现。

## 最小复现

两个文件放 `test/` 下，两张 32×32 纯色图打进 128 图集，放大 6 倍绘制。

`uv_bleed.game`

```
texture_size : 128
width : 640
height : 400
background : 0x101820
entry : uv_bleed.lua
```

`uv_bleed.lua`

```lua
local soluna = require "soluna"

local SZ = 32

local function solid(r, g, b)
	return string.rep(string.pack("BBBB", r, g, b, 255), SZ * SZ)
end

soluna.preload {
	{ filename = "@white", content = solid(255, 255, 255), w = SZ, h = SZ },
	{ filename = "@red", content = solid(210, 40, 40), w = SZ, h = SZ },
}

local rects = soluna.load_sprites {
	{ name = "white", filename = "@white" },
	{ name = "red", filename = "@red" },
}

local args = ...
local batch = args.batch

local ZOOM = 6

local callback = {}

function callback.frame(count)
	batch:layer(ZOOM, 30, 60)
	batch:add(rects.white, 0, 0)
	batch:layer()

	batch:layer(ZOOM, 300, 60)
	batch:add(rects.red, 0, 0)
	batch:layer()
end

return callback
```

```sh
cd test && ../bin/<platform>/release/soluna uv_bleed.game
```

白色方块四周会出现一圈半透明边（实测四周各 3 行：由内向外 211 / 136 / 83，内部 255；取值方式是用 `screencapture -x -o -l` 指定窗口 ID 截图后逐行求均值，背景色经系统色彩管理后是 18 左右）。
数值比按权重算的单次线性混合更暗：直通 alpha 的图集双线性插值到全透明 texel 时颜色与 alpha 同时减半，而默认材质（`src/material_util.c`）按 `SRC_ALPHA` 混合，alpha 又乘了一次（`255 × (1-f)²`）；越界权重的结论不变。

纯色块分不清"边缘混合"和"整张图被位移"，验证 uv 改动时请改用 1px 棋盘格（`v = ((x + y) % 2 == 0) and 255 or 0`）：1:1 绘制应逐像素 255 / 0。

## 上游反馈与最终做法

上游（cloudwu）的立场：sprite 本来就带 alpha，引擎按矩形映射采样是对的；不想要
alpha 边，应该让原图自己多留一圈像素。这条意见站得住，本仓库照此执行。

最终做法不碰引擎，改在打包期（`tools/atlas_plan.py`，`make assets` 触发）：

- 部件贴图下采样到目标尺寸后，四周各复制最外一行/列 1px（extrude），`PAD = 1`；
- `.dl` 的 `cw/ch` 随之 +2，`build/atlas/parts_plan.json` 记 `pad: 1`；
- `tools/export_rig.py` 把 pivot 换算到补边后的贴图：
  `pivot' = (pad + pivot × 内容宽) / 贴图宽`（0.5 对称补边仍是 0.5，其余 pivot 会变）。

代价（全量 6068 张部件图实测）：部件面积 +2.6%，battle 组 58.8M → 60.3M texel，
页数 16 不变，常驻 VRAM 400MB 不变。

为什么不是「只补有问题的那几张」：部件图按 alpha 包围盒紧裁，bbox 的定义就是
「刚好包住 alpha>0」，所以最外一圈天然有内容——仓库内 66 张部件图里 65 张边缘
`alpha > 0`（唯一干净的是全透明影子），按打包分辨率统计 `>=128` 的有 57 张。
这是紧裁 sprite 的共性，白名单会随素材变更随时失效。

## 为什么不用「uv 整体内缩」

`uv_base + 0.5 + uv_offset * (w-1)/w` 把采样点从 texel 中心推到边界，1:1 也会变糊，
实测棋盘格会退化成 86~198 的灰块。extrude 不改映射、只改数据，1:1 零退化。

`src/maskquad.glsl`、`src/sdftext.glsl` 里也是同一套 `uv = (uv_base + uv_offset) * texsize`，
但文字是 SDF，字形外要留一圈 padding 给距离场衰减；mask 的用途需单独评估。这两处
本仓库没有做数据侧补边。

## 已撤销的方案：片元 clamp

曾经在 `src/texquad.glsl` 与 `clibs/pvzmat/perspective_quad.glsl` 里把采样点夹进
`[x + 0.5, x + w - 0.5]`（`patches/soluna/0002-uv-clamp.patch`）。它能消除暗边、1:1 零
退化，但等于用引擎去补数据的洞：对本来就是渐隐边缘的图，它会把最外半个 texel 的
淡出也削掉。现已撤销，`patches/soluna/` 清空。

## 验证

- 数据侧：遍历 `build/atlas/battle.dl` 的 6068 个部件，四边外沿像素与往里一圈逐像素
  相等、四角等于角点像素 → 6068/6068 通过（extrude 没有漏边、没有错位）。
- 运行时：`make engine`（texquad 回上游）+ `make assets-full` 后实机 1600×900 战斗场景，
  部件无错位、无白框；`make test` 全绿；`make audit-atlas` 25 页 / 400MB（上限 512）。
- 机制量测（clamp 时期，`test/uv_bleed` 128 图集、32×32 白块放大 6 倍）：四边各 3 行
  由内向外 211 / 136 / 83，内部 255，clamp 后四边 255。extrude 是同一件事的数据侧
  版本——越界那格从「透明空格」换成「边缘像素副本」，量化结果等价。1:1 棋盘格
  逐像素 255/0，补边前后一致。

## 实机 A/B：补边几乎看不出来（重要）

同一关（`PVZ_STAGE=1179`）、`PVZ_RIG_FREEZE=0.6` 锁相位、2560×1300，分别用
`PAD=0`（等价修复前）与 `PAD=1` 打包后截图逐像素对比：

| 对象 | 有差异像素 | 平均 | 最大 |
| --- | --- | --- | --- |
| 向日葵整株（花盘+叶） | 0.48% | 0.27 / 255 | — |
| 豌豆射手头（探针 6×，内容区对齐后） | 0.04% | 0.01 / 255 | 19 |
| 4 个部件探针（头/叶/向日葵头/领带 × 四边）最外 1 texel 带均值 | — | — | Δ≤1 |

差异严格落在每个部件矩形的边界那一行/列，内部和画序完全一致。但幅度极小，**1× 下不可见**。

原因是这套美术本身就抵消了这个问题：部件按 alpha 包围盒紧裁后，矩形边缘只在一两个
切点（花瓣尖、叶尖）上真正不透明，其余边本就是渐隐到 0，矩形外那一格混进来本来就是空，
补不补一样。

反过来说，截图里最抢眼的那条横线（向日葵花盘上沿）在补边前后逐行均值差 0～3/255，
而且它在**同一 y 位置的纯草坪上也一样存在**（x=1500 / 2000 的草坪列同样有 Δ≈115 的台阶）：
那是战斗 HUD 顶栏（`src/ui/hud.lua` 的 `top_bar`，0xcc 半透明色块，高 186 设计像素）
的下边界，横跨整片草坪，与采样、与美术都无关。

所以判定渲染瑕疵时，“拿植物截图找线”会直接撞上 UI 叠层：先把无植物的同 y 像素拉出来
对照，否则很容易把 HUD/遮罩边界当成 sprite 缺陷（本轮就这么错过一次）。

结论：当时把“补边”当成低收益的数据整形——后面两节会说明这个结论也是错的：
肉眼可见的部件缝由另一条线治过（`tools/manifest/seam_order_fixes.json` 改画序），
而真的与采样有关的痕迹，要用“留空白”而不是“复制边缘”才能治（见下）。

## 复制边缘会画出矩形框（已否决）

`PAD=1` + `extrude()`（四周复制边缘像素）是错的，错在**只看了差异像素的占比，没看差异落在哪里**。

同关同帧锁相位、同窗口尺寸，只把 `PAD` 从 0 换成 1，逐像素相减：

- 差异像素 11512 个（0.30%），**全部集中在每张图的矩形四边**，最大差 202
- 差异图放大后直接就是 3+3 个矩形框，肉眼一眼可见

机制：部件按 alpha 包围盒紧裁，矩形最外一行/列本身就带着描边的半透明尾巴
（实测 `16804` 上/下/左/右四边 alpha>=25 的比例 16%~37%，最大 182~247）。把这一行
复制出去，等于把“描边”沿矩形拉直成一条线；实机 `f≈2.5` 再放大一次，就是一圈 2~3px 的框。

## 最终做法：留 1px 空白，而不是复制边缘

真正要解决的不是“矩形外取到什么”，而是**内容贴着矩形边**这件事本身。四周加 1px 透明
空白（`PAD = 1`、`PAD_COPY = False`）后，矩形最外 1 texel 恒为透明，越界取样只会取到
自己的空白；内容边缘挪进了 1 texel，不再与矩形边重合。

- 数据：`battle.dl` 的 `cw/ch` 各 +2（`p16804` 84×50 → 86×52）、`parts_plan` 带 `pad: 1`，
  `scale`（=屏上尺寸/贴图像素）仍按内容算，pivot 对称留白后仍是 0.5 → 内容位置与大小不变。
- 实机同相位同窗口 A/B：PAD=0 与 PAD=1 在花盘区域逐像素最大差 **1**，即画面没变；
  45s autoplay 场景（12 株植物 + 4 僵尸）放大 3 倍逐个看，贴矩形的直边/直角消失。
- 代价：battle 组 texel +2.6%，页数与 VRAM 不变。

上游在 `76ebe61`（*Add solidquad, see issue #127*）给的是同一思路的**引擎版**：只对声明
`solid = true` 的 sprite，在打包时四边各留 1px 并由 `image.blit_border` 复制边缘（uv 仍是
内容矩形，不加宽），默认对所有 sprite 不动。那种做法适合“内容压满矩形、边缘 alpha=1”的
硬边图；我们的部件是软边，用数据侧留空白就够，也不需要 `solid` 标记。

## 顺手修掉的：HUD 顶栏高度不对

查到那条横线是 `top_bar` 之后顺手量了客户端：`.shots/apk-mode-std.png`（1920×1080 APK 帧）里棕色条到 y=136 结束，y=138 起就是草坪——**真实高度 138**，我们写的是 186。

186 的后果有两层：

- 越过 Pool 场景的网格上沿（`gen/data/scenes.lua` 的 `grid.y = 172`），草坪最上面 14px 天生被压；
- 第 1 行植物的头顶（脚点在 `row_bottom(1)`，整株约 134 设计像素）正好探进条里，被 `0xcc` 的深绿压暗，边界就是 `top_line` 那条 3px 线。

改法（`src/ui/hud.lua`）：`top_bar` 高度 186 → 138、`top_line` 跟着贴在条底、卡槽 `CARD_H 128 → 112` 与 `CARD_Y 26 → 22` 让卡仍收在条内。AB 截图见 `build/shots/hud-fix-ab.png`。

## 超出本做法：mipmap 仍需更宽的边

上面只靠「无 mipmap 时 footprint 恒为 2×2 texel」，所以 1px 够。若将来引擎生成
mipmap，低 LOD 的 footprint 远大于 1 个 texel，要按级数加宽 extrude（`PAD` 从 1 调大），
或者改用各向异性过滤。

## 上游 eaf1577 复核：多 bundle 加载崩溃与最小补丁

`eaf1577` 把 sprite sampler 改成 `wrap_u/v : edge`，同时给每个 sprite 顶/左留 1px
（`gen_rect_uv` 里 `+1`，solid 时 `+2`，打包区用 `texture_size - 1`）。方向是对的——
**这 1px 与我们数据侧 `PAD = 1` 等价**，实测把 `PAD` 改回 0 只靠引擎偏移，画面逐像素一致，
所以资源侧不再需要留白（`p16804` 从 86×52 回到 84×50，texel 约 -2.6%）。

但它在我们工程上加载第三个 `.dl` 就崩，`src (20 x 17) is out of dst (2048 x 2048) + (2030, 2030)`，
traceback 在 `render.lua:333` 的 `blit_border`。三个原因：

1. **坐标被 OR 污染（致命）**：`sprite_bank` 是全局单例（`loader.lua`），`load` 第二个包时
   `pack_sprite` 会把“最后一页”已打包的旧 rect 一起重排；`gen_rect_uv` 写的是
   `rect->u = (sr->x + 1) << 16 | rect->u`，旧 x 还在高 16 位，OR 后变成 `new_x | old_x`。
   旧代码是 `sr->x << 16 | (sr->w - 1)`（干净覆盖），抽成 `gen_rect_uv` 之后这步丢了。
2. **solid 位寄存在 `u` 的 bit31，写坐标时被清掉**：第一次 pack 后标记消失，第二次重排不再按
   solid 留 `+2`，但 `render.lua` 仍按 `obj.solid` 调 `blit_border` → 边框写进邻居。
   复现：白块先打包，再 load 一个包触发同页重排，白块右边界 `255/255/255 → 217,139,136`（红块串入）。
3. **`blit_border` 没填四个角**：只拷了上下两行与左右两列。白块 6 倍下四边已是 255，
   四角实测 `202,191,223 / 191,179,179`（内部 255）。

另外更正本文早前的说法：**repeat 采样不会串色**（最右/最下一定是空像素）。那次“右边界串入红块”
的实测其实是第 2 条造成的，与 wrap 模式无关。

修法只有三处，不动 `+1`/`+2` 偏移、不动 `texture_size - 1`：`struct sprite_rect` 加独立
`solid` 字段；`gen_rect_uv` 用低 16 位干净重建坐标；`pack_sprite` 里长宽同样取低 16 位。
（这份补丁已随上游 `aad3079` 收口而删除，对照见文末「上游 aad3079 收口」。）

验证（`eaf1577` + 本补丁，`PAD = 0`）：`ui 180 / battle 6221 / cards 527` 三个包全部 `ok=true`，
整局 0 条 warning，第 4 波 8 株植物 + 5 僵尸画面正常，`make test` HOST OK。

```diff
diff --git a/src/spritemgr.c b/src/spritemgr.c
index cabf5fb..d54070a 100644
--- a/src/spritemgr.c
+++ b/src/spritemgr.c
@@ -31,9 +31,7 @@ lbank_add(lua_State *L) {
 		return luaL_error(L, "Invalid sprite size (%d * %d)", w, h);
 	if (dx < -0x8000 || dx > 0x7fff || dy < -0x8000 || dy > 0x7ffff)
 		return luaL_error(L, "Invalid sprite offset (%d * %d)", dx, dy);
-	if (solid) {
-		w |= SOLID_MASK;
-	}
+	r->solid = solid ? 1 : 0;
 	r->u = w;
 	r->v = h;
 	r->off = (dx + 0x8000) << 16 | (dy + 0x8000);
@@ -44,13 +42,12 @@ lbank_add(lua_State *L) {
 
 static void
 gen_rect_uv(struct sprite_rect *rect, stbrp_rect *sr) {
-	if (rect->u & SOLID_MASK) {
-		rect->u = (sr->x + 2) << 16 | (rect->u & ~SOLID_MASK);
-		rect->v = (sr->y + 2) << 16 | rect->v;
-	} else {
-		rect->u = (sr->x+1) << 16 | rect->u;
-		rect->v = (sr->y+1) << 16 | rect->v;
-	}
+	// 每次都干净重写：低 16 位是长宽，高 16 位是坐标。
+	// 旧写法 `| rect->u` 会把上一次的 x OR 进来，第二次打包（重排最后一页）时坐标越界。
+	int x = sr->x + (rect->solid ? 2 : 1);
+	int y = sr->y + (rect->solid ? 2 : 1);
+	rect->u = (uint32_t)(x << 16 | (rect->u & 0xffff));
+	rect->v = (uint32_t)(y << 16 | (rect->v & 0xffff));
 }
 
 static int
@@ -67,10 +64,9 @@ pack_sprite(struct sprite_bank *b, stbrp_context *ctx, stbrp_node *tmp, stbrp_re
 			rect->texid = last_texid;
 			stbrp_rect * sr = &srect[rect_i++];
 			sr->id = i;
-			unsigned w = rect->u;
-			unsigned h = rect->v;
-			if (w & SOLID_MASK) {
-				w &= ~SOLID_MASK;
+			unsigned w = rect->u & 0xffff;
+			unsigned h = rect->v & 0xffff;
+			if (rect->solid) {
 				w += 2;
 				h += 2;
 			}
diff --git a/src/spritemgr.h b/src/spritemgr.h
index 4dfc4e0..acdf64f 100644
--- a/src/spritemgr.h
+++ b/src/spritemgr.h
@@ -11,6 +11,7 @@ struct sprite_rect {
 	uint32_t off;	// (dx + 0x8000) << (dy + 0x8000)
 	uint32_t u;		// x << 16 | w
 	uint32_t v;		// y << 16 | h
+	uint32_t solid;		// solid 标记单独存，不借用 u 的 bit31（否则写坐标时会被抹掉）
 };
 
 struct sprite_bank {
```

## 上游 aad3079 收口：本地补丁已删

我们把上面这份分析贴进 #127 后，cloudwu 当天晚上给了等价改法，pin 随之从 `eaf1577`
升到 `aad3079 bugfix`（后来又跟到 `899cca4`，见下节），
`patches/soluna/0001-spritemgr-repack-coords.patch` 删除：

- 坐标污染：`gen_rect_uv` 开头先 `rect->u &= 0xffff; rect->v &= 0xffff;` 再 `|= (sr->x+1) << 16`，
  旧 x 不再被 OR 进来（与我们「低 16 位干净重建」等价）；
- solid 标记：`struct sprite_rect` 改成 `uint16_t texid; uint16_t flags;`，`SOLID_MASK`
  由 `0x80000000` 变 `1`，`pack_sprite` 判 `rect->flags & SOLID_MASK` 决定 `+2`。

## 上游 899cca4：noalpha 管线，已跟

`899cca4 add solid/noalpha pipeline` 现在是 master HEAD，pin 随之从 `aad3079` 提到这里。
逐行看的是本地这个对象（不是 issue 里的一句话）：

- `drawmgr.c`：`append_default_material()` 多一个 `flags` 参数，分批条件从「texid 相同」变成
  「texid 且 flags 都相同」。我们所有 sprite 的 flags 都是 0，分批边界与合并结果不变。
- `material_default.c`：多一条 `noalpha` 管线，draw 时用 `prim->sprite - 1` 反查
  `bank->rect[sprite].flags` 决定走哪条。这个反查是有界的：默认材质路径的 prim 由
  `append_draw()` 保证 `0 < index < rect_n`，`index <= 0` 走外部材质；而 quad/text/clip/mask
  都写 `prim.pos.sprite = -material_id`，不会落到这条路径；`material_default.new` 构造时
  本来就强制要 `sprite_bank`，`m->bank` 非空。
- `spritemgr.c/h`：`SOLID_MASK` 改名 `SPRITE_FLAG_SOLID`，语义不变。

所以升级没有行为风险，代价只是重新编译一次 `make engine`。收益目前是零（本项目没有任何
`solid = true` 的 sprite，`src/`、`tools/` 里 grep `solid` 零命中），跟上去是为了不再和上游
HEAD 分叉：下一次改 `sprite_rect` 时不会又积累一个「只差一个提交」的 pending。

`blit_border` 四角**上游仍未修**（`899cca4` 没碰 `image.c`：只拷了上/下两行与左右两列，
`canvas_blit_border` 里没有 `(x-1,y-1)` 等四处角点拷贝）。不开 `solid` 就无影响。

## 上游留给 yuchanns 的两条，与本仓库无关

`899cca4` 之后 cloudwu 又提了两点，都不是给我们的：

- **render target 应该带独立 flag**（能识别成 rt，再决定要不要 noalpha）。本项目不用
  render target（`src/` 里没有 `render_target` / `render.target` 命中）。
- **`premultiplied` 应该从 `struct texture_view` 挪到 sprite bank 的 flags**：预乘是 sprite
  的属性而不是 texture 的属性，同一张图集里可以一部分预乘、一部分不预乘。本项目不开预乘
  （`src/`、`clibs/` 里 grep `premult` 零命中，图集与部件贴图一律直通 alpha）。
