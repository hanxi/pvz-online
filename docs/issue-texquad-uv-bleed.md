# 图集 sprite 边缘的暗边 / 叶尖缝

## 暗边

缩放不为 1 或落在亚像素位置时，双线性采样会取到 sprite 矩形外：贴图是按 alpha 包围盒
紧裁的，最外圈自带半透明尾巴；越界取到透明格或 REPEAT 对侧，就出现一圈暗边。

上游立场：sprite 本就带 alpha，引擎按矩形采样是对的，不想要 alpha 边应由数据侧留白。
本项目最终做法（`tools/atlas_plan.py`）：

- `PAD = 1` 且作用于**所有独立贴图**（骨骼部件、`fx_*`、卡面、立绘）；只有 `bg_*`
  背景贴片不留白。改这个值必须 `make assets rigs`：pad 改变矩形宽高，rig 的 pivot
  要按 `parts_plan` 的 pad 字段重算。
- **为什么必须全局**：引擎每个 sprite 只预留 1px（`sr->w = w+1`），uv 是 `[x+1, x+1+w]`，
  最外圈片元的采样中心落在 `x+w+0.5` —— 刚好压在紧邻的下一张图上，双线性会混入它的
  像素。只给骨骼部件留白时，阳光、卡面、工具图标这些 `fx`/`cards` 贴图仍会出现贴边的
  矩形亮框（2026-12-12 实测）。留白后混进来的是双方各自那 1px 透明边，线才消失。
- **背景贴片例外**：它们是连续图像切块，留白会在拼接处露出 1px 缝，而越界混到的本来
  就是相邻背景内容，无害。
- **不要用 `.dl` 的 `solid : true`**：引擎对 solid sprite 走 `noalpha` 管线
  （`material_default.c`），alpha=0 的区域会被画成黑色块，本项目的美术全带透明边。
- 若将来启用 mipmap，1px 不够，需要按级数加宽或改用各向异性过滤。

历史上的片元 clamp（`0002-uv-clamp.patch`）已撤销：它会把渐隐边缘的最外半个 texel
也削掉，属于用引擎补数据的洞。

## 叶尖缝

叶尖贴图自带偏暗描边，`sortingOrder` 又让叶尖画在叶片之上，摆动时描边扫进叶片内部，
形成 1~3 设备像素暗线。渲染层已排除骨骼变换、降采样、uv/pad、预乘。

修法只改绘制顺序：`tools/manifest/seam_order_fixes.json` 白名单 +
`tools/export_rig.py` 覆盖 `order`，把叶尖压到叶片之下。验收用 `make seam-verify`
（压暗 >30 灰阶失败）。**不要改贴图抹暗像素**，会啃掉叶尖轮廓。

上游相关修复：`aad3079` 修掉 `gen_rect_uv` 坐标污染与 solid 标志位（本地补丁已删），
`899cca4` 新增 solid/noalpha 管线（本项目不传 `solid`，无行为影响）。
`bf26cfc` 把预乘/RT 标志收到 sprite flags（外部材质按 flags 选管线）；本项目只写 0，
仍走默认混合管线。
