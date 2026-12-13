# soluna 本地补丁

当前使用原版 Soluna `f43453b`，已包含[空白图集页初始化修复](../../docs/issue-texquad-uv-bleed.md)。

## 历史

- `0005-drawmgr-external-group`：曾在引擎里把无纹理圆角和带纹理骨骼拆批。
  现在分别注册 `sdf_rrect` 和 `perspective_quad`，由原版引擎按材质 ID 分批。
  旧工作区若已应用补丁，可从升级前的项目提交取出该补丁，用 `git apply --reverse --check`
  核实后撤销这一份补丁。详见 [Soluna 讨论 #131](https://github.com/cloudwu/soluna/discussions/131#discussioncomment-20324841)。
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
