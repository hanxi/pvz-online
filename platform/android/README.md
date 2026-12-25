# Android 原生构建

`build.sh` 用 luamake 调用原版 Soluna `c7b9100` 的 NDK 目标，生成 `libsoluna_android.so`。
工程根 `make.lua` 再通过 `platform/android/make.lua` 构建 `pvzmat`、`lsocket` 和 `tls` 模块，
不需要 CMake。APK 同时带上 NDK 的 `libc++_shared.so`。Android Activity 调用上游 Sokol 的 NativeActivity 入口，
Soluna 自己读取 APK 路径和原生模块目录，无需本地补丁或自有 C 启动桥。游戏共用桌面版的 Lua、配表和素材。
`GameActivity` 保留 CA 落盘，并以 UTF-8 字节数组对接上游的 URL、任务标题和图标 JNI 接口。
Soluna 从 APK 归档直接读取图集、音频和字体，应用私有文件目录用于存档和 TLS CA。
主菜单先上传字形图集，战斗和卡面图集在对应场景首次使用时加载。

本地在 Linux 构建，需要 JDK 17、Ninja、zip、Android SDK 和 Python 素材依赖；
luamake 与 sokol-shdc 来自 Soluna 子模块，Linux glibc 需 ≥ 2.38：

```sh
sdkmanager 'ndk;28.2.13676358' 'platforms;android-35' 'build-tools;35.0.0'
make host-lua data assets rigs
bash platform/android/build.sh tmp/android-build build/pvz-android.apk
adb install -r build/pvz-android.apk
```

工作目录应为空。默认同时构建 `arm64-v8a` 和 `x86_64`。可用 `PVZ_ANDROID_ABIS=x86_64`
只构建模拟器包。脚本默认使用 `~/.android/debug.keystore`，也可传 `PVZ_ANDROID_KEYSTORE`
及签名别名、密码环境变量。发布签名见 [官网与 Nightly 发布](../../website/README.md)。

设备需要 Android 10 和 OpenGL ES 3.1。启动日志用 `adb logcat -s Soluna PVZ` 查看。
两份 Android 补丁的上游化记录见 [Soluna 补丁说明](../../patches/soluna/README.md)。

游戏窗口允许背景延伸到横屏短边的摄像头区域，横版交互画布按 1920×1080 等比居中。
设置中的横版/竖版选择由 Lua 存档恢复，`GameActivity` 经上游 URL 分发请求对应系统方向；
`configChanges` 保留当前 Activity。竖版菜单和普通草坪试玩使用独立视口，复杂战斗暂保留横版。
在 Redmi K40 上横握手机，确认摄像头侧的背景延伸到屏幕边缘，应用窗口覆盖 2400×1080。
进入设置切换简体中文和 English，检查主菜单与按钮的文字、颜色和触控，再进入一场战斗
检查阳光数和卡牌文字。[Android 屏幕缺口适配](https://developer.android.com/develop/ui/views/layout/display-cutout)
