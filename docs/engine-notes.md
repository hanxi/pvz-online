# Soluna 引擎约束与取舍

pin `bf26cfc`（`feat/rt-sprite-flags` 合入）。变换是「定点 + 相似变换」，接入骨骼动画有三条约束；
结论是不为渲染改引擎的几何/变换设计，全部在工程内消化。

## 1. `batch:add` 只有平移

`src/render_batch.c` 的 `lbatch_add` 只读 `x` / `y`；缩放和旋转必须通过
`batch:layer(s, r, x, y)` 或嵌套 layer。每个骨骼部件是 `layer` + `add` + `layer()` 三次调用。
当前同屏约 300 部件/帧稳定；不够时先降 LOD 或缓存，不改引擎。

## 2. 变换是相似变换

`struct transform{ x, y, s, r }`（x/y 23.8 定点、s 19.12 定点、r 12bit），
`struct layer{ s, r, x, y }`：只有单标量缩放 + 旋转 + 平移，无法表达非均匀缩放与反射。

- Unity 的 `scale:{sx,sy}` 非均匀缩放只能取 `(sx+sy)/2` 或烘焙进位置；
- 负 `s` 等价旋转 180°，不是水平翻转。

## 3. 水平镜像走 extlua 材质

上游结论（#125 → #69 → #73）：核心不加 flip 位，而是提供 `perspective_quad` 材质——
CPU 侧把 sprite 四角算成 3x3 单应矩阵，`scale_x/scale_y` 可负，天然支持反射。
`7134913` 把它从核心移出，现为 extlua 外部材质。

本项目落地：

- `main.game`：`extlua_preload : pvzmat` / `extlua_material : perspective_quad` /
  `extlua_material_path : src/material/?.lua`。
- `clibs/pvzmat/` 派生自上游 sample（不 patch 上游），`make pvzmat` 编成
  `build/lib/pvzmat.<ext>`；wasm 由 `make web-ext` 产出 `bin/wasm/pvzmat.wasm`。
- `src/material/perspective_quad.lua` 是材质工厂；`src/view/rig.lua` 的
  `Rig:draw(batch, x, y, scale, flip)` 在翻转时绕根轴取反 x、旋转与 pivot，
  并按 sprite id 缓存镜像流。

代价：翻转部件单独成材质 run（每个翻转实体 +1 draw call，z 序不变），且依赖 extlua 模块。
`bf26cfc` 起外部材质按 sprite flags 选预乘/无 alpha 管线（不再看 texture view 的
`premultiplied` 字段）；本项目不给 sprite 设 `PREMULTIPLIED` / `SOLID`，仍走默认管线。

## 4. 圆角矩形走同一个材质的 SDF 分支

UI 圆角（`src/ui/theme.lua` 的 `round_rect`）以前只能切横条模拟圆弧，边缘质量靠超采样。
现在默认路径是片元里的有向距离场（SDF）：

- 同一个 `perspective_quad` 材质多一个分支：stream 第二个 primitive 的 `ext->sprite = -2`
  （`PQUAD_RRECT`）标记「圆角矩形」；payload 12B（`w/h×4` 定点、半径、描边宽度、
  填充 `0xAARRGGBB`、描边色 RGB565），顶点属性只多 6 个 `rr_*`。
- 顶点着色器自己展开 quad（外扩 1 设备 px 给过渡带），片元算 `sd_rbox`，
  `cov = clamp(inside + 0.5, 0, 1)` 得到等价 Skia/Cairo 的 1px 解析覆盖；
  描边用 `inside` 与 `rim` 的差做 `mix(rimc, fill, t)`，内外两侧各 0.5px 过渡。
- 一个形状 = 1 个 instance（band 路径一个胶囊在 2x 下是几十个 quad），也不依赖超采样。
  位置直接用设备像素：**不要再套 `batch:layer(K)`**，那会把位置也乘上 K；
  canvas 的全局 layer（`S, ox, oy`）已经完成设计坐标→设备像素的换算。
- 拿不到 extlua 模块（单测 / 没编 pvzmat）或 `PVZ_UI_SDF=0` 时退回原来的横条路径。

两个坑（已踩过）：

- 材质的纹理槽 1 必须从一开始就是合法 view。SDF 图元没有纹理（drawmgr 给
  `texid = -1`），`render.lua` 不会更新该槽；空句柄会让 `sg_apply_bindings` 校验失败，
  整批绘制静默丢掉。工厂里绑了一个 1x1 占位纹理。
- 占位 view/image 必须挂到工厂返回的表上（`keepalive`）：`bindings` 只存裸句柄，
  Lua GC 回收 userdata 时 `__gc` 会 `sg_destroy_view`，同样表现为「开屏几秒后圆角全部消失」。

## 定点精度（已由上游修复）

- 负角度：`sprite_transform_set` 的三处 `% 4096` 已改为 `& 0xfff`（`cf34d9f`）；
  骨骼大量使用 `batch:layer(s, -rot, ...)`，pin 必须包含该提交。
- 极小缩放 `0 < s < 1/8192` 被截断为 0，上游按精度取舍不修；rig 缩放远高于阈值。

## 本地补丁

上游合入后删补丁并同步 `patches/soluna/README.md`。`make engine-patches` 幂等，
挂在 `engine` / `web-ext` 前；Docker 的 `runtime` 阶段也会打。当前是 `0004-web-highdpi`
与 `0005-drawmgr-external-group`。

音频解码：上游 `e4a9430 link vorbis/ogg` 把 `3rd/miniaudio/extras/stb_vorbis.c` 编成
独立目标（Makefile 的 `vorbis.o`、luamake 的 source），`audio.c` 只留 header-only include。

| 格式 | 开箱 | 说明 |
| --- | --- | --- |
| WAV | 是 | dr_wav 内嵌 |
| FLAC / MP3 | 否 | `MA_NO_FLAC` / `MA_NO_MP3` |
| Ogg Vorbis | 是 | 上游自带 stb_vorbis |
| Opus / libvorbis | 否 | 需外部库，未 vendored |

pin 低于 `e4a9430` 时 `.ogg` 一律返回 `MA_INVALID_FILE`（“Invalid file”），旧构建靠
`patches/soluna/0003-miniaudio-vorbis.patch` 按官方两段式配方补解码器（实现段的
`L` / `R` / `C` 宏要 `#undef`）；该补丁已随 pin 升级删除。

### `0004-web-highdpi.patch`

Web 端自绘 UI 的圆角是逐设备像素横条，1 物理像素台阶在 DPR=1 的窗口上很明显，
而 MSAA 对整数像素边界无效。补丁做三件事：

- wasm 的 `entry.c` 打开 `d.high_dpi = true`（写在 `init_settings` 之后：Lua 的
  `init` 回调会把 `high_dpi` 覆写回 `main.game` 的默认值），让 canvas 后备缓冲扩到
  CSS 尺寸的 N 倍，浏览器再缩回，等效 SSAA；站点壳把 `devicePixelRatio` 抬到 ≥2
  （`?pvz_ss=1` 回退对照），3 倍封顶。
- `get_app_info` / `render_target_swapchain` 在 wasm 下直接用 framebuffer 像素做坐标
  空间（不除 `sapp_dpi_scale()`）：只放大画布不够，几何还得按物理像素建才能吃到超采样。
- `appevent.h` 的鼠标/触摸坐标与 resize 也不再折成逻辑像素，三层同一套坐标。

native 保持 1x（Retina 上整屏 ×4 是真实填充率，没验过性能）。
改完必须重编 wasm；旧 runtime 不会自动具备。
完整的成因与原理（为什么 MSAA 无效、坐标空间怎么切、几何侧还要做什么）见
[issue-ui-antialias.md](issue-ui-antialias.md)。
