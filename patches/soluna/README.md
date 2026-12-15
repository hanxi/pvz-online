# soluna 本地补丁

固定版本是 Soluna `f43453b`，已包含[空白图集页初始化修复](../../docs/issue-texquad-uv-bleed.md)。

## `0006-android-native`

原版 `entry.c` 在 NDK 下匹配 `__linux__`，选择桌面 OpenGL 和 X11 IME。用 Android 工具链
编译未补丁的 `src/entry.c` 会触发 Sokol 的 `unknown 3D API selected for Android`。
即使 Android 构建独立生成 GLES 着色器，编译选项也无法让原版 `entry.c` 采用它们，
因为该文件自己定义了图形后端并直接调用 Linux IME。Sokol 还会在 NativeActivity 启动时
用空参数调用 `sokol_main`，应用需要为 APK 路径和 extlua 提供入口。

补丁使用 Sokol 自带的 NativeActivity 与 OpenGL ES 3.1，把启动参数交给项目侧的
`platform/android/host.c`，系统字体和手柄采用无设备的默认分支，URL 交给 Activity。
着色器、打包、APK 资源挂载及签名均在项目侧。`make engine-patches` 与 Docker runtime
使用同一补丁，桌面和 wasm 继续走原平台分支。上游支持独立的 Android 启动参数和 GLES
后端后即可撤销。验证方法见 [Android 原生构建](../../platform/android/README.md)。

## `0007-sdftext-color-uniform`

Redmi K40（Android 13，Adreno 650）上用固定版 Soluna 的 SDF 文本着色器进入主菜单，
可复现标题和按钮文字全透明。日志确认内置字体已加载，着色器探针也能显示正常的字形采样。
`glGetUniformiv` 读回的 ARGB 与 CPU 一致，片元着色器解出的 alpha 却为 0。改用无符号移位后，
在窗口延伸到摄像头区域的版本上冷启动仍能复现。项目的字体、采样器和画布设置无法改变
内置文本材质解包颜色的方式。

补丁在 C 层提交每批字形前把 ARGB 拆为归一化的 RGBA，着色器直接接收 `vec4`，并用原有的
SDF 覆盖率乘以颜色 alpha。上游采用等价实现后可撤销补丁。用 Redmi K40 验证中英文标题、
按钮正文与战斗数字的显示及颜色。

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
