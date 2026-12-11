# 骨骼水平镜像

soluna 的变换是 `s·R(θ)`（只有 `s/r/x/y`），无法表达反射；负 `s` 会被当成旋转 180°。
上游 #125 的结论：核心不加 flip 位，改为提供 `perspective_quad` extlua 材质，
四角用 3x3 单应矩阵，`scale_x/scale_y` 可负。

本项目落地：

- `clibs/pvzmat/` 派生自上游 sample，`main.game` 用 `extlua_preload : pvzmat`。
- `src/material/perspective_quad.lua` 是材质工厂；`src/view/rig.lua` 的
  `Rig:draw(..., flip)` 翻转时绕根轴取反 x、旋转与 pivot，并按 sprite id 缓存镜像流。
- 不复制图集；翻转部件单独成材质 run（每个翻转实体 +1 draw call，z 序不变）。
- native 用 `make pvzmat`，wasm 用 `make web-ext` 产出 `bin/wasm/pvzmat.wasm`。

验证：`tools/rig_flip_probe.lua` 同一姿态镜像前后 silhouette 宽一致、包围盒中心对根轴
对称、脚底 y 不变；`PVZ_FLIP_TEST=1` 可在战斗里全僵尸镜像。
