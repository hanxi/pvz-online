# soluna 本地补丁

上游 pin `bf26cfc`。当前只有一个补丁：

| 文件 | 作用 |
| --- | --- |
| `0005-drawmgr-external-group.patch` | 外部材质分块时，不把无纹理图元并进有纹理的批 |

```sh
make engine-patches   # 幂等；engine / web-ext 已依赖；Docker 的 runtime 阶段也会打
```

判定：`git apply --reverse --check` 能反着摘掉说明已打过，跳过。打完 `git status` 显示
`3rd/soluna (modified content)` 属预期。

超采样不需要补丁：`main.game` 写 `high_dpi : true`（soluna 原生设置，`init_desc` 落到
`sapp_desc`），站点壳把 `devicePixelRatio` 抬到 ≥2，后备缓冲 = CSS×dpr，浏览器缩回即
等效 SSAA。坐标空间保持上游语义——圆角的质量由工程侧的片元 SDF 负责，不依赖像素量化。

## 0005-drawmgr-external-group

`drawmgr.c` 把相邻、同材质、同贴图的外部材质图元并成一个 draw element，这一批走哪条
pipeline（premultiplied / straight alpha）由**第一个实例**的 sprite 标志决定。

`perspective_quad` 现在多了一个分支：`sprite == -2` 表示圆角矩形 SDF（无纹理，片元自己
算覆盖）。原分组循环只对 `sprite >= 0` 校验贴图，于是「骨骼部件在前、圆角矩形在后」
会被并成一批，圆角按 premultiplied 画，半透明投影明显发黑。

修法：`sprite < 0` 的图元只和同样无纹理的一批；反向遇到有纹理的直接断开。
上游合并后删本文件并同步本页。

## 历史

- `0004-web-highdpi`：曾用补丁在 wasm 强开 `high_dpi` 并把尺寸/投影/输入换成 framebuffer
  像素。圆角改 SDF 后坐标空间不再需要改，`high_dpi` 改由 `main.game` 设置，补丁退役。
- `0003-miniaudio-vorbis`：给 `audio.c` 编入 stb_vorbis 解 `.ogg`。上游 `e4a9430` 把
  `stb_vorbis.c` 变成独立编译单元后删除；pin 必须 ≥ `e4a9430`，否则 `.ogg` 报
  `MA_INVALID_FILE`。
- `0001-spritemgr-repack-coords`：修 `gen_rect_uv` 坐标污染与 solid 标志位，上游
  `aad3079` 等价修复。
- `0002-uv-clamp`：片元 clamp 消暗边但会削掉渐隐边缘，改为数据侧 `PAD = 0` 后撤销。
- 更早的 spritemgr 丢页（#128）由上游 `f5b0ece` 修复，见
  `docs/issue-image-upload-slot.md`、`docs/issue-texquad-uv-bleed.md`。

## 约定

- 不改 `3rd/` 内容；补丁放本目录，`engine-patches` 按文件名顺序打。
- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删文件并同步本页。
- 改补丁后验证干净树能打上：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```
