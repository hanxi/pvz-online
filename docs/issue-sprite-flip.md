# sprite batch 无法镜像（水平翻转），另附两个实测 bug

pin `6722911`，用 `render.batch` + `spritemgr` 渲染骨骼动画，需要部件级镜像。

## 镜像不可用

变换恒为 `s·R(θ)`（`transform/layer` 只有 `s/r/x/y`），`det >= 0`。最接近的负 `s` 实测：
`batch:layer(-1, 0, x + w, y)` 位置镜像了（110 → 90），但 scale 被 clamp 成 4081 倍，quad 尺寸爆炸。

其他入口同样堵死：`texquad.glsl` 的 uv 与几何共用无符号 `u/v`；`sprite_bank:add()` 拒绝 `w <= 0`；
blit / colorquad / mask / clip 无纹理 uv；`render_target_size(..., flip)` 只是整屏 Y 朝向。

## 建议

水平翻转即可（垂直 = 水平 + 旋转 180°，一位标志覆盖四种组合），不加 draw call、不复制图集。
`batch:layer` 加第 5 参或 `batch:flip()`，在 `texquad.glsl` 里同时镜像 `uv.x` 与 `pos.x`（宽度已在 `u & 0xffff`）。

## 顺带两个 bug

**1. 负旋转角越界读 `sin_lut`**

`t->r = (int)(r * 2048/π) % 4096` 留下负值，`sincos_lut()` 的 `(unsigned)d` 直接索引 `sin_lut[4096]`。

```
-- batch:point 是逆变换
batch:layer(1, -math.pi/2, 100, 0); batch:point(10,0) -> 0, 0        -- 应为 0, -90
batch:layer(1,  math.pi/2, 100, 0); batch:point(10,0) -> 0, 90       -- 正常
```

**2. 极小缩放被截断为 0**

`(int32_t)(s * 4096)` 在 `0 < s < 1/8192` 时得 0（恰好 0 会被 `Scale can't be 0` 拦住）。

```
batch:layer(1e-4, 0, 100, 0); batch:point(10,0) -> -368640, 0        -- 应为 -900000
```

`-368640 = -90 × 4096`，可反推 `t->s == 0`；渲染侧 `sprite_apply_scale()` 把 0 编成 `0xff000`，
解码为 scale 0，quad 塌成一点。

## 想确认

1. flip 能否进核心？若可以，放 `sr` 还是顶点数据里？
2. 这两个 bug 是已知问题吗？

---

## 结案（2026-12-10）

已提为 [cloudwu/soluna#125](https://github.com/cloudwu/soluna/issues/125)（由 #68 → #69 讨论转入）。
上游答复：

- **问题一（负角度越界读 `sin_lut`）已修**：`cf34d9f` 把三处 `% 4096` 改成 `& 0xfff`。
  这个 bug 是 `sprite_transform_set`（外部浮点→内部定点）引入的；骨骼渲染里
  `batch:layer(s, -rot, x, y)` 天天走负角度，所以 pin 必须跟到这版。
- **问题二（极小缩放截断为 0）按取舍不修**：1/8192 的最小缩放精度已超过一般屏幕分辨率，
  属于「精度不够时的期望行为」而非缺陷；我们的 rig 缩放远高于该阈值。
- **flip 不进核心**：维护者选择新增材质而非 `sr` 里的 flip 位，第一版是核心
  `soluna.material.perspective_quad`（PR #73，`3c71c49`）；后来 `7134913`
  （render: support register external material）把它移出核心，变成 extlua 外部材质。

因此工程侧不再做构建期镜像图集，改为接上游材质（已落地）：

- `main.game`：`extlua_preload : sample` / `extlua_material : perspective_quad` /
  `extlua_material_path : src/material/?.lua`；`cpath` 只能由命令行传入，写在 `run.sh`。
- `src/material/perspective_quad.lua`：材质工厂（照抄上游 test 的接法）。
- `src/view/rig.lua`：`Rig:draw(batch, x, y, scale, flip)`。翻转时部件 x 绕根轴线取反、
  旋转取反、pivot 偏移改取镜像侧（`offx = (1-px)*w`），sprite 换成
  `pqmat.sprite(id, { cos_angle = -1 })` 的流并按 sprite id 缓存。
- 验证：`tools/rig_flip_probe.lua`（`./run.sh entry=tools/rig_flip_probe.lua`）同一姿态
  正常/镜像并排 + 重叠绘制，实测 silhouette 宽 86px 一致、包围盒中心对根轴对称（+27 / -27）、
  脚底 y 不变；战斗场景 `PVZ_FLIP_TEST=1` 全僵尸镜像，朝向与遮挡正常。