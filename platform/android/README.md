# Android 原生构建

`CMakeLists.txt` 用 NDK 把固定版 Soluna、Lua 和 Sokol 编成 `libpvzengine.so`，并为 APK 构建
`pvzmat`、`lsocket` 和 `tls` 模块。Android Activity 调用 Sokol 的 NativeActivity 入口，
再由 `host.c` 传递 APK 路径和原生模块目录。游戏共用桌面版的 Lua、配表和素材。
Soluna 从 APK 归档直接读取图集、音频和字体，应用私有文件目录用于存档和 TLS CA。
主菜单先上传字形图集，战斗和卡面图集在对应场景首次使用时加载。

本地在 Linux 构建，需要 JDK 17、CMake、Ninja、zip、Android SDK 和 Python 素材依赖：

```sh
sdkmanager 'ndk;28.2.13676358' 'platforms;android-35' 'build-tools;35.0.0'
make engine-patches host-lua data assets rigs
bash platform/android/build.sh tmp/android-build build/pvz-android.apk
adb install -r build/pvz-android.apk
```

工作目录应为空。默认同时构建 `arm64-v8a` 和 `x86_64`。可用 `PVZ_ANDROID_ABIS=x86_64`
只构建模拟器包。脚本默认使用 `~/.android/debug.keystore`，也可传 `PVZ_ANDROID_KEYSTORE`
及签名别名、密码环境变量。发布签名见 [官网与 Nightly 发布](../../website/README.md)。

设备需要 Android 10 和 OpenGL ES 3.1。启动日志用 `adb logcat -s PVZ` 查看。
引擎端的最小适配见 [Soluna 补丁说明](../../patches/soluna/README.md)。
