# 图集 sprite 边缘的暗边 / 叶尖缝

## 暗边

缩放不为 1 或落在亚像素位置时，双线性采样会取到 sprite 矩形外：贴图是按 alpha 包围盒
紧裁的，最外圈自带半透明尾巴；越界取到透明格或 REPEAT 对侧，就出现一圈暗边。

上游立场：sprite 本就带 alpha，引擎按矩形采样是对的，不想要 alpha 边应由数据侧留白。
本项目最终做法（`tools/atlas_plan.py`）：

- `PAD = 0`、`PAD_COPY = False`：不复制边缘，也不额外留白；靠 pin `eaf1577` 起
  引擎给每个 sprite 顶/左留的 1px。
- **不要开 `PAD_COPY`**：复制边缘会把描边沿矩形拉直成肉眼可见的框。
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
