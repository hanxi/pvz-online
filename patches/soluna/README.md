# soluna 本地补丁

上游 pin `bf26cfc`（`Merge pull request #130 from yuchanns/feat/rt-sprite-flags`）。
当前两个补丁：

| 文件 | 作用 | 状态 |
| --- | --- | --- |
| `0004-web-highdpi.patch` | wasm 开 high_dpi 做超采样 + 输入/尺寸统一用物理像素 | 在用 |
| `0005-drawmgr-external-group.patch` | 外部材质分块时不把无纹理图元并进有纹理的批 | 在用 |

```sh
make engine-patches   # 幂等；engine / web-ext 已依赖
```

判定方式：`git apply --reverse --check` 能反着摘掉说明已打过，直接跳过。
Dockerfile 的 `runtime` 阶段用同样的判定再打一次（上下文可能带开发机已打的补丁）。
打完 `git status` 显示 `3rd/soluna (modified content)` 属预期。

## 0004-web-highdpi

文件名里的能力就三件事，**没有 MSAA**（试过：4x 采样对自绘 UI 的整数像素横条无效）：

- `entry.c`：wasm 下 `d.high_dpi = true`。站点壳把 `devicePixelRatio` 抬到 ≥2，
  sokol 把 canvas 后备缓冲扩到 CSS×dpr，浏览器再双线性缩回，等效 SSAA。赋值**必须
  写在 `init_settings` 之后**：Lua 的 `init` 回调走 `soluna.app.init_desc`，会按
  `main.game` 的默认值把 `high_dpi` 覆写回 `false`（不改 `main.game` 是因为 native
  不该跟着开）。
- `entry.c` 的 `get_app_info` 与 `render_target.c` 的 `render_target_swapchain`：
  wasm 下**坐标空间直接用 framebuffer 像素**，不再除 `sapp_dpi_scale()`。只放大 canvas
  不够：soluna 默认把 Lua 侧尺寸折回逻辑（CSS）像素，几何就仍落在 CSS 像素网格上，
  超采样只对贴图采样有效、对自绘圆角的边缘无效。`dpi_scale` 置 1 后 scissor 也不折算。
- `appevent.h`：鼠标/触摸坐标不再除 `sapp_dpi_scale()`，`RESIZED` 传
  `framebuffer_width/height`；三者（Lua 尺寸、绘制坐标、输入坐标）同一套物理像素。

native 保持上游语义（`high_dpi` 未开、`dpi_scale == 1`，行为与改动前一致）。
改完必须重编 wasm（`make web-ext`）或重建镜像；旧 runtime 不会自动具备。
为什么 MSAA 不行、为什么坐标空间也得换，见 [../../docs/issue-ui-antialias.md](../../docs/issue-ui-antialias.md)。

## 0005-drawmgr-external-group

`drawmgr.c` 把相邻、同一材质、同一贴图的外部材质图元并成一个 draw element；
这一批用哪条 pipeline（premultiplied / straight alpha）由**第一个实例**的 sprite 标志决定。

本工程的 `perspective_quad` 材质现在多了一个分支：`sprite == -2` 表示「圆角矩形 SDF」
（无纹理，片元自己算覆盖）。原来的分组循环只对 `sprite >= 0` 校验贴图，所以
「骨骼部件在前、圆角矩形在后」会把两者并成一批，圆角矩形被按 premultiplied 画，
卡片投影（alpha 0x40）明显变脏。

修法：`sprite < 0`（无纹理）的图元只和同样无纹理的一批；反向遇到有纹理的直接断开。
上游若合并，删本文件并同步本页。

## 历史

- `0003-miniaudio-vorbis.patch`：按 miniaudio 官方配方给 `audio.c` 编入 stb_vorbis，
  让 `.ogg` 能解码。上游 `e4a9430 link vorbis/ogg` 把 `3rd/miniaudio/extras/stb_vorbis.c`
  改成独立编译单元（Makefile 的 `vorbis.o`、luamake 的 source），`audio.c` 只留
  header-only include 后删除。pin 必须 ≥ `e4a9430`，否则 `.ogg` 又报 `Invalid file`。
- `0001-spritemgr-repack-coords.patch`：修 `gen_rect_uv` 坐标污染与 solid 标志位，
  上游 `aad3079` 等价修复后删除。
- `0002-uv-clamp.patch`：片元 clamp 采样点消暗边，会削掉渐隐边缘；改为数据侧
  `PAD = 0` + 引擎顶/左 1px 后撤销。
- 更早的 spritemgr 丢页（#128）由上游 `f5b0ece` 修复；详见
  `docs/issue-image-upload-slot.md` 与 `docs/issue-texquad-uv-bleed.md`。

## 约定

- 不改 `3rd/` 内容；补丁放本目录，`engine-patches` 按文件名顺序打。
- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删文件并同步本页。
- 改补丁后验证干净工作区能打上：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```
