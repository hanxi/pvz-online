# soluna 本地补丁

固定版本是 Soluna `c7b9100`，当前没有生效的本地补丁，native、Android 与 wasm 均使用原版引擎。
该版本已包含[空白图集页初始化修复](../../docs/issue-texquad-uv-bleed.md)。

## 历史

- `0006-android-native`：上游 `62c4168`（[#138](https://github.com/cloudwu/soluna/pull/138)）
  已支持 Android GLES3、NativeActivity、APK 路径、原生模块加载与 URL 分发。项目用 luamake 调用
  上游 `libsoluna_android` 目标，删除 CMake 和自有 `host.c`，Activity 对接上游的字节数组 JNI。
  构建与设备验收见 [Android 原生构建](../../platform/android/README.md)。
- `0007-sdftext-color-uniform`：Redmi K40 的 SDF 文字透明问题由上游 `050ae17`
  （[#133](https://github.com/cloudwu/soluna/pull/133)）修复。上游用
  `unpackUnorm4x8(uint(color)).zyxw` 解 ARGB，替代片元中的有符号移位，不再需要 CPU RGBA 补丁。
  设备回归仍需检查中英文标题、按钮、战斗数字与颜色。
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

- 不直接改 `3rd/` 内容；升级时更新 submodule 指针并同步嵌套依赖。
- `engine-patches` 与 Docker 保留通用应用入口；本目录没有 `.patch` 时均为空操作。
  新补丁必须先满足 [AGENTS.md](../../AGENTS.md) 的上游缺陷取证与项目侧方案验证原则。
- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删文件并同步本页。
- 改补丁后验证干净树能打上：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```
