# 骨骼动画审核（anim-review）

把 `gen/rigs/*.lua` 逐帧离线渲染成图，自动挑可疑帧，定位「动画不对但不知道哪一帧」。
产物在 `build/review/`（生成物，不入库）。

## 使用

```sh
make anim-review                              # 全部实体/状态
make anim-review KEYS=SunFlower               # 只看向日葵
make anim-review ARGS="--fps 30 --zoom 4"     # 更细采样、更大图
python3 tools/anim_review.py --check          # 只分析，有问题退出码 1
```

前提：`make rigs`（`gen/rigs`）+ `make assets`（部件贴图），`lua` 在 PATH 或
`3rd/soluna/bin/...`。部件优先读 `build/parts/<Key>/<sid>.png`，否则读
`assets/anim-parts/<sid>.webp` 并压到元数据屏上尺寸。

注意 `gen/rigs` 的 `sprites[sid]` 是 `{ 贴图宽, 贴图高, pivot.x, pivot.y, f }`，
`f` = 屏上尺寸 / 贴图像素。渲染时必须像 `src/view/rig.lua` 一样把 `f` 乘进缩放：
均匀部件乘层缩放，非均匀部件乘每轴几何缩放。

## 产物

| 路径 | 内容 |
| --- | --- |
| `build/review/index.html` | 总入口：帧数、可疑项、接触表 |
| `build/review/<Key>/viewer.html` | 逐帧播放器 |
| `build/review/<Key>/<state>/fNNN.png` | 单帧（同状态统一裁剪，可 diff） |
| `build/review/<Key>/<state>/sheet.png` | 接触表 |
| `build/review/report.md` / `report.json` | 人读 / 机器读报告 |

## 检测项

| kind | 含义 | 默认阈值 |
| --- | --- | --- |
| `hole` | 部件间被包围的窄缝（1~3px） | 面积 ≤ 200，≥ 8 |
| `seam` | 原本叠压/相邻的部件某帧接触骤降 | 低于常态 0.5 |
| `line` | 叶片内部突然多出深色线 | 瞬时暗线 > max(24, 常态×4) |
| `jump` | 相邻帧位移/缩放突变 | 6 设计像素 / 15% |
| `flicker` | 部件消失 1~2 帧又出现 | — |
| `sort` | 绘制顺序反复改写 | 变化 > 2 帧 |

误报处理：

- **接缝伪影**：亚像素边界上两贴图各只有部分覆盖，非整数倍双线性放大后凑不出 1，
  会凭空出现 1px 暗缝。默认 `--ss 2`：先在 `zoom×ss` 合成再盒式降采样；
  设 1 会把假缝引回来。
- 花瓣/叶子间的圆形镂空是背景可见区，`hole` 按最小边长 + 长宽比过滤；
  多数帧都存在的窄缝降级为 `hole_static`。
- `die` 这类剧烈动作允许较大单帧位移，报告仍列出，需人确认。
- 换图（不同尺寸贴图）不会被判成 `hole/jump`。

## 叶尖缝

症状：叶片内部出现 1~3 设备像素暗线，随摆动移动；1 倍下几乎不可见，放大 2~3 倍明显。
成因：叶尖贴图自带偏暗的半透明描边，`sortingOrder` 让叶尖画在叶片之上。
已排除骨骼变换、降采样、uv/pad、alpha 预乘（见 `issue-texquad-uv-bleed.md`）。

修法：只改绘制顺序，把叶尖压到叶片之下（`tools/manifest/seam_order_fixes.json`）。
`tools/export_rig.py` 生成 `gen/rigs` 时按白名单覆盖 `order`，不动贴图与骨骼。
向日葵叶内压暗 41/41 帧 → 0/41。

- 白名单条目 `"部件名": {"order": 5, "under": "叶片部件名"}`；验收只查这一对。
- `make seam-scan` 列候选；`make seam-verify` 对白名单跑全状态全帧，
  压暗 >30 灰阶即失败。
- 不要改贴图抹暗像素：会啃掉叶尖轮廓。美术正解是「内侧接缝不描边 + 重叠 ≥4px +
  切缝不滑移」。

## 与实机对齐

工具渲染的是变换层理想结果，不模拟 GPU 采样与图集提交时序。冻结同一个相位：

```sh
PVZ_SCENE=battle PVZ_AUTOPLAY=1 PVZ_RIG_FREEZE=0.95 ./run.sh
PVZ_SCENE=battle PVZ_AUTOPLAY=1 PVZ_RIG_FREEZE_FILE=/tmp/pvz-phase ./run.sh
echo 0.95 > /tmp/pvz-phase
```

冻结只影响骨骼播放，逻辑与渲染正常跑；优先级高于正常播放，并跳过状态混合。

## 相关工具

- `tools/audit_rigs.lua`（`make audit-rigs`）：纯数值审计，无图。
- `tools/render_rig_frames.py`：早期联系表渲染器，只支持单标量缩放。
- `tools/anim_review.lua`：逐帧导出绘制参数（TSV）；改 `rig.lua` 的采样/变换语义要同步。
