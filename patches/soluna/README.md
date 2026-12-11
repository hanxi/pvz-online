# soluna 本地补丁

上游 pin `bf26cfc`（`Merge pull request #130 from yuchanns/feat/rt-sprite-flags`）。
当前一个补丁：

| 文件 | 作用 | 状态 |
| --- | --- | --- |
| `0005-drawmgr-external-group.patch` | 外部材质分块时不把无纹理图元并进有纹理的批 | 在用 |

```sh
make engine-patches   # 幂等；engine / web-ext 已依赖
```

判定方式：`git apply --reverse --check` 能反着摘掉说明已打过，直接跳过。
Dockerfile 的 `runtime` 阶段用同样的判定再打一次（上下文可能带开发机已打的补丁）。
打完 `git status` 显示 `3rd/soluna (modified content)` 属预期。

> 超采样**不需要补丁**了：`main.game` 写 `high_dpi : true` 就行（soluna 原生设置，
> 上游 `init_desc` 会把它落到 `sapp_desc`）。Web 端由站点壳把 `devicePixelRatio` 抬到
> ≥2（`website/src/main.ts`）→ 后备缓冲 = CSS×dpr，浏览器缩回 = 等效 SSAA。
> 之前还需要把坐标空间换成 framebuffer 像素（`0004`），是因为自绘圆角是“逐行横条”、
> 几何被量化在像素网格上；现在圆角走片元 SDF，几何不再量化，坐标空间保持上游语义即可。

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

- `0004-web-highdpi.patch`：wasm 强开 `high_dpi` 并把尺寸/投影/输入三处换成 framebuffer
  像素。改完 SDF 圆角后这三处坐标改动不再必要（几何不再被像素量化），`high_dpi` 也改由
  `main.game` 设置，补丁退役。拿掉坐标空间后的差异：band 回退路径又回到 CSS 像素
  粒度（只在 `PVZ_UI_SDF=0` / 单测时才会走到），SDF 羽化宽度从 1 设备 px 变成 dpr 设备 px。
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
