# Soluna 引擎约束与我们的取舍

soluna（pin `aad3079`，2026-12-10 上游 tip）的渲染变换是「定点 + 相似变换」，接入 APK 骨骼动画时有三条硬约束。
结论：**不提 issue 要求改设计、不打本地 patch**，全部在工程内消化；水平镜像已由上游的 extlua
`perspective_quad` 材质解决，不再走构建期镜像（参见第 3 节与 docs/issue-sprite-flip.md）。

## 1. `batch:add` 只有平移，没有 per-draw 缩放/旋转

- 事实：`src/render_batch.c` 的 `lbatch_add` 只读 `x`/`y`（`luaL_optnumber(L,3/4)`）；
  缩放/旋转必须通过 `batch:layer(s, r, x, y)` 或嵌套 layer。
- 影响：每个骨骼部件是 `layer` + `add` + `layer()` 三次调用。
- 取舍：当前关卡同屏 ≤10 僵尸（约 300 部件/帧）稳定；30 僵尸待压测，
  若不够就先降 LOD/缓存，不回引擎。

## 2. 变换是相似变换：单标量 scale + 旋转 + 平移

- 事实：`struct transform{ x, y, s, r }`（x/y 23.8 定点、s 19.12 定点、r 12bit），
  `struct layer{ s, r, x, y }`。非均匀缩放与反射都无法表达。
- 影响：
  - Unity 的 `scale:{sx,sy}` 非均匀（squash/stretch）只能取 `(sx+sy)/2` 或烘焙进位置；
  - 无法水平镜像（负 s 等价旋转 180°，不是翻转）。
- 取舍：M1 的 8 个实体主干动作里非均匀缩放极少，直接取平均；镜像走外部材质（第 3 节）。

## 3. 水平镜像：走 extlua `perspective_quad` 材质

- 事实：相似变换矩阵 `R(θ)·s·I` 无法产生 `diag(-1,1)`；负 `s` 等价旋转 180°，不是翻转。
- 上游结论（cloudwu/soluna#125 → #69 → #73）：核心没加 flip 位，而是新增 `perspective_quad`
  材质——CPU 侧把 sprite rect 四角算成 3x3 单应矩阵，`scale_x/scale_y` 可负，天然支持反射。
  2026-04-27 的 `7134913` 把它从核心移出，现以 extlua 材质形式存在
  （C 钩子 `extlua/extlua_sample.c`，着色器 `extlua/perspective_quad.glsl`）。
- 落地方式：`main.game` 声明 `extlua_preload : sample` / `extlua_material : perspective_quad`，
  材质工厂在 `src/material/perspective_quad.lua`，镜像流由 `ext.material.perspective_quad` 生成；
  `cos_angle = -1` 时 `w = depth`、`scale = 1`，等价绕 pivot 水平翻转。
- 取舍：不复制图集；代价是翻转部件单独成材质 run（每个翻转实体 +1 draw call，
  drawmgr 只按提交顺序切 run、不重排，所以 z 序不受影响），且依赖上游 sample 模块。
  实测（`tools/rig_flip_probe.lua`）同一姿态镜像前后 silhouette 宽 86px 一致、
  包围盒中心对 x 轴对称（+27 / -27），脚底 y 不变。

## 定点精度与角度取模（已由上游修复）

- `sprite_transform_set` 把外部浮点转内部定点：`% 4096` 会留下负角度并越界读 `sin_lut`，
  `cf34d9f` 全部改成 `& 0xfff`（#125 问题一）。骨骼里 `batch:layer(s, -rot, ...)` 大量走负角度，
  所以这个 pin 必须跟上。
- 极小缩放在 `0 < s < 1/8192` 时被截断为 0；上游明确按精度取舍不修（#125 问题二），
  我们的 rig 缩放远高于该阈值，无影响。

## 若将来要提 issue

非均匀缩放不建议提：会破坏定点乘加与合批前提，属于引擎的设计目标，不是缺陷。