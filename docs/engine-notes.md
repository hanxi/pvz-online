# Soluna 引擎约束与取舍

pin `bf26cfc`（`feat/rt-sprite-flags` 合入）。引擎的变换是「定点 + 相似变换」，骨骼动画与
自绘 UI 都在这套约束下落地：不为渲染改引擎的几何/变换设计，全部在工程内消化。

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

- `main.game`：`extlua_preload : pvzmat` / `extlua_material : { perspective_quad sdf_rrect }` /
  `extlua_material_path : src/material/?.lua`。
- `clibs/pvzmat/` 派生自上游 sample（不 patch 上游），`make pvzmat` 编成
  `build/lib/pvzmat.<ext>`；wasm 由 `make web-ext` 产出 `bin/wasm/pvzmat.wasm`。
- `src/material/perspective_quad.lua` 是材质工厂；`src/view/rig.lua` 的
  `Rig:draw(batch, x, y, scale, flip)` 在翻转时绕根轴取反 x、旋转与 pivot，
  并按 sprite id 缓存镜像流。

代价：翻转部件单独成材质 run（每个翻转实体 +1 draw call，z 序不变），且依赖 extlua 模块。
`bf26cfc` 起外部材质按 sprite flags 选预乘/无 alpha 管线（不再看 texture view 的
`premultiplied` 字段）；本项目不给 sprite 设 `PREMULTIPLIED` / `SOLID`，仍走默认管线。

## 4. 圆角矩形使用独立的 SDF 材质

UI 圆角（`src/ui/theme.lua` 的 `round_rect`）以前只能切横条模拟圆弧，边缘质量靠超采样。
现在默认路径是片元里的有向距离场（SDF）：

- `sdf_rrect` 和 `perspective_quad` 各有一个材质 ID，Soluna 按 ID 分批。两者共用 shader，
  各自提供实例数据。圆角的 `ext->sprite = -1` 表示无纹理，payload 为 12B（`w/h×4` 定点、
  半径、描边宽度、填充 `0xAARRGGBB`、描边色 RGB565）。
- 顶点着色器自己展开 quad（向外多扩 1 像素给过渡带），片元算 `sd_rbox`，
  `cov = clamp(inside + 0.5, 0, 1)` 得到等价 Skia/Cairo 的 1px 解析覆盖；
  描边用 `inside` 与 `rim` 的差做 `mix(rimc, fill, t)`，内外两侧各 0.5px 过渡。
- 一个形状 = 1 个 instance（band 路径一个胶囊在 2x 下是几十个 quad），也不依赖超采样。
  位置直接用当前坐标空间（设计 → 窗口像素）：**不要再套 `batch:layer(K)`**，那会把位置也乘上 K；
  canvas 的全局 layer（`S, ox, oy`）已经完成设计坐标→窗口像素的换算。
- 拿不到 extlua 模块（单测 / 没编 pvzmat）或 `PVZ_UI_SDF=0` 时退回原来的横条路径。

两个坑（已踩过）：

- 材质的纹理槽 1 必须从一开始就是合法 view。SDF 图元没有纹理（drawmgr 给
  `texid = -1`），`render.lua` 不会更新该槽；空句柄会让 `sg_apply_bindings` 校验失败，
  整批绘制静默丢掉。`src/material/pvzmat.lua` 给圆角绑了一个 1x1 占位纹理。
- 占位 view/image 必须挂到工厂返回的表上（`keepalive`）：`bindings` 只存裸句柄，
  Lua GC 回收 userdata 时 `__gc` 会 `sg_destroy_view`，同样表现为「开屏几秒后圆角全部消失」。

## 5. 资源生命周期：图集不可卸载

GPU 资源只在整体退出时释放（`entry.c` 的 `app_cleanup` → `sg_shutdown`），运行期没有逐资源回收：

| 资源 | 运行期释放 | 依据 |
| --- | --- | --- |
| 图集页、sprite bank 条目 | 否 | bank 只有 `add`（满报 `Too many sprite`）；`render.image` 无 `__gc`，`render.c` 留有 `sg_destroy_image` TODO；`STATE.textures/views` 只增 |
| loader 解码后的 RGBA | 否 | `filecache` 强引用；`S.pack` 把裸指针交给 render 服务 blit，最后一页重排还要重读 |
| 字形图集 | 不需要 | 固定 2048²、64×64 槽 LRU 复用，满了报 `Too many glyph` |
| 已 import 的字体数据 | 否 | `fontmgr.lua` 的 `namelist` 持有；`truetype.unload` 只清 enable 位 |
| 音频声部 | 是 | `sound_uninit` / `__gc`；非流式按文件名引用计数归零即卸载，流式只留 2 秒缓冲 |

`load_sprites` 的代价在最后一页：`texture_n` 是最后一页的页号（不是页数），再次 `pack` 时
`texid == texture_n` 的 rect 与新精灵一起重排、整页重传（2048² = 16MB）；更早的页冻结，
页数只在装不下时增长。因此装载放在进关/进选关前，不在战斗中途补包；末页 UV 每次装载都会变，
**按 sprite id 缓存只是必要条件**：同一个 id 的 rect 也会变，所以任何把 uv 烘进实例的缓存
（外部材质 command stream、`batch:add` 之外的预烘焙数据）都必须按图集代数失效
（`src/view/sprites.lua` 的 `epoch`，`make test` 的 `tests/render.lua` 锁这条）。
构建期按包序累积装箱估算页数，不是「包数 × 16MB」。

加卸载要同时处理：bank 的失效语义（`drawmgr` 只校验 `id < bank_n`）、页号回收与 target
页号（0xffff 倒序）的冲突、`STATE.textures/views` 与材质纹理槽的同步失效。

## 定点精度（已由上游修复）

- 负角度：`sprite_transform_set` 的三处 `% 4096` 已改为 `& 0xfff`（`cf34d9f`）；
  骨骼大量使用 `batch:layer(s, -rot, ...)`，pin 必须包含该提交。
- 极小缩放 `0 < s < 1/8192` 被截断为 0，上游按精度取舍不修；rig 缩放远高于阈值。

## 本地补丁

当前使用原版 Soluna。外部材质分批补丁的退役记录见 `patches/soluna/README.md`。

音频解码上游自带，不需要补丁：

| 格式 | 开箱 | 说明 |
| --- | --- | --- |
| WAV | 是 | dr_wav 内嵌 |
| FLAC / MP3 | 否 | `MA_NO_FLAC` / `MA_NO_MP3` |
| Ogg Vorbis | 是 | `e4a9430` 起 stb_vorbis 编成独立目标 |
| Opus / libvorbis | 否 | 需外部库，未 vendored |

pin 低于 `e4a9430` 时 `.ogg` 会返回 `MA_INVALID_FILE`。

## 超采样：`high_dpi` + 抬 dpr

文字/精灵靠 SSAA 去阶：后备缓冲 = CSS×dpr，浏览器合成时缩回。`main.game` 写
`high_dpi : true`（soluna 原生设置，`init_desc` 落到 `sapp_desc`），站点壳把
`devicePixelRatio` 抬到 ≥2（`?pvz_ss=1` 回退 1×）。**不需要引擎补丁，坐标空间
保持上游语义**。

- dpr 本来就 ≥2 的手机/Retina 不增加像素；dpr=1 的桌面是 4 倍填充。native 跟着一起开
  （dpr=1 无变化，Retina 未验性能，不想要就删那一行）。
- 改 `main.game` 后要重编 wasm / 重建镜像才生效。
- 为什么 MSAA 不行、SDF 怎么算、什么情况下才真要换坐标空间，
  见 [issue-ui-antialias.md](issue-ui-antialias.md)。
