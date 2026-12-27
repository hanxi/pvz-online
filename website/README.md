# 官网与 Nightly 发布

`website/` 放游戏官网。首页介绍游戏，提供 Nightly 下载和在线试玩入口。
`platform/web/` 放 Vite 试玩壳。Docker 的 `web-dist` 阶段把两者合成一个静态站点，
首页在 `/`，Soluna 试玩在 `/play/`。

```sh
make web-dist       # 构建官网和试玩到 website/dist
npx wrangler@4 login
make deploy         # 部署已有的 website/dist，缺失时自动构建
```

试玩开发与本地 nginx 容器见 [Web 试玩壳](../platform/web/README.md)。

## 应用图标

[图标 SVG 源稿](../platform/branding/icon.svg)由官网和试玩页直接用作网站图标，试玩页的
主屏图标使用同目录下的 192 和 512 像素 PNG。桌面包用 PNG 设置窗口或 Dock 图标，
Android 打包时用 PNG 生成自适应启动器图标。

更新 SVG 后，从仓库根目录用 CairoSVG 更新两个 PNG。

```sh
for size in 192 512; do
  cairosvg platform/branding/icon.svg --output-width "$size" --output-height "$size" \
    -o "platform/branding/icon-$size.png"
done
```

## GitHub Actions

每天北京时间 08:17 从 `main` 构建。各平台全部构建成功后，上传所有附件和 `SHA256SUMS.txt`，
更新固定的 [`nightly` 预发布](https://github.com/hanxi/pvz-online/releases/tag/nightly)，
再把同一次构建的 Web 压缩包部署到 Cloudflare Workers。

手动运行时，在 GitHub **Actions → Nightly → Run workflow** 选择 `main`。手动运行和定时运行
使用同一条流程，都会构建所有平台、更新预发布，再部署官网和试玩。

```sh
gh workflow run nightly.yml --ref main
```

Nightly 通过 `tools/nightly_mac.sh` 调度 `macos-arm.yml`。ARM64 首选 `macos-15`，未获分配超过
10 分钟或 GitHub 明确报告分配失败后，改用标签为 `pvz-nightly-arm64` 的仓库 runner。
已开始的构建失败会直接报错。Intel 包仍由 `macos-15-intel` 构建。子任务要求 main 仍指向
本次发布的提交，期间有新提交时请重新运行 Nightly。

备用机需 Apple 芯片、Xcode 命令行工具和 Homebrew 的 python3、imagemagick、ninja。
公开仓库应使用隔离的运行环境，避免 runner 访问个人文件和凭据。调度回归可运行
`bash tests/nightly_mac.sh`（先设置 TMPDIR）。

Actions 需要 `CLOUDFLARE_API_TOKEN`（Account → Workers Scripts → Edit）及
`CLOUDFLARE_ACCOUNT_ID` 两个仓库 Secret。绑定自定义域名时，把官网根 URL 配到仓库变量
`PVZ_DEMO_URL`，供部署自检使用。`wrangler.jsonc` 托管 `website/dist`，缺文件返回 404。

## 下载与启动

| 平台 | Nightly 附件 | 启动方式 |
| --- | --- | --- |
| Windows x64 | `pvz-windows-x64.zip` | 解压到可写目录，运行 `Play.cmd` |
| macOS Apple 芯片 | `pvz-macos-arm64.tar.gz` | 解压，运行 `Play.command` |
| macOS Intel | `pvz-macos-x64.tar.gz` | 解压，运行 `Play.command` |
| Linux x64 | `pvz-linux-x64.tar.gz` | Ubuntu 24.04 或兼容系统，运行 `./play.sh` |
| Android | `pvz-android.apk` | Android 10+，需要 OpenGL ES 3.1，支持 arm64-v8a 和 x86_64 |
| 离线 Web | `pvz-web-offline.zip` | 解压后运行 `python3 serve.py`（Windows 用 `py -3 serve.py`），在支持 WebGPU 的浏览器打开 `http://127.0.0.1:8090/play/` |

Linux 便携包依赖系统的 OpenGL、X11、ALSA 和 fontconfig。桌面包把 `save.json` 写在游戏目录。
Android 存档在应用私有目录。离线 Web 包包含完整单机资源，存档按本地浏览器的站点地址保存。
Python 服务只监听 `127.0.0.1`，并为 WASM 线程添加隔离响应头。

## Android 签名

在仓库配置以下 Secret 可让连续的 Nightly APK 使用同一张签名证书并覆盖安装。既有签名的
别名应为 `pvz-nightly`。

- `PVZ_ANDROID_KEYSTORE_BASE64` 保存签名库的 Base64 内容。
- `PVZ_ANDROID_STORE_PASSWORD` 保存签名库密码。
- `PVZ_ANDROID_KEY_PASSWORD` 保存签名密钥密码。

未配置签名库时，CI 使用当前 runner 的调试签名，连续构建的签名可能不同，需要卸载旧包，
卸载会清除旧包的应用存档。
