# 植物大战僵尸复刻 · Web(wasm) 版
#
# 五段式：
#   toolchain  emscripten/emsdk（与 3rd/soluna 的 CI 同一版本）+ python/pillow/numpy 等工具
#   runtime    native + emcc 编出 soluna.js + soluna.wasm + worker（只依赖 3rd/）
#   side       extlua side module：材质 + 网络桥 → pvzmat.wasm（只依赖 clibs/ + make.lua）
#   resources  配表/图集/音频/骨骼 → gen/ + build/（依赖配表、黏土原画、资源快照和战斗单位清单）
#   site       node 把运行时与游戏文件打进 platform/web/ 的 vite 试玩站点 → nginx 静态托管，
#              附带 pthread 必需的 COOP/COEP 响应头
#
# 另有一个 dev 阶段（tools/dev.sh 用）：只到 toolchain，不 COPY 源码，运行时以
# 宿主 uid/gid 挂载仓库跑 make test / make verify；不参与站点产物，也不替代 native 运行。
#
# 阶段按输入切分，docker 层缓存跟着生效：改 src/ 只重跑 site（半分钟量级），
# 改美术或单位清单重跑 resources，只有动 3rd/ 才重编 wasm。
#
# 前提：构建上下文里要带已检出的 3rd/ 子模块（runtime 阶段不联网 clone）：
#   make setup
#
# 构建与运行：
#   docker build -t pvz-web .
#   docker run --rm -p 8080:8080 pvz-web        # → http://localhost:8080
#
# 国内网络访问 Docker Hub 被墙时走加速站（镜像引用会自动拼成 <DOCKERHUB>/library/... 与
# <DOCKERHUB>/emscripten/emsdk:4.0.17）：
#   docker build --build-arg DOCKERHUB=docker1.hanxi.cc -t pvz-web .
# pip / npm 同样可覆盖：--build-arg PIP_INDEX_URL=... --build-arg NPM_REGISTRY=...
#
# 不走 make engine：那是 native 构建（还会编出给 extlua 用的 build/lib/pvzmat.so），
# wasm 侧只认 luamake -compiler emcc 的产物。

ARG DOCKERHUB=docker.io
ARG EMSDK_IMAGE=${DOCKERHUB}/emscripten/emsdk:4.0.17
ARG UBUNTU_IMAGE=${DOCKERHUB}/library/ubuntu:24.04
ARG NODE_IMAGE=${DOCKERHUB}/library/node:22-bookworm-slim
ARG NGINX_IMAGE=${DOCKERHUB}/library/nginx:1.27-alpine

# emsdk 官方镜像基于 Ubuntu 22.04，而 3rd/soluna 里预编译的 luamake / sokol-shdc 是在
# glibc ≥ 2.38 的系统上编的（22.04 只有 2.35，直接跑会 GLIBC_2.38 not found）。
# 所以只从官方镜像里拿 /emsdk，运行基座换成 24.04。
FROM ${EMSDK_IMAGE} AS emsdk

FROM ${UBUNTU_IMAGE} AS toolchain
COPY --from=emsdk /emsdk /emsdk
# node 目录名随 emsdk 版本变化，升级 EMSDK_IMAGE 时跟着改（构建第一步会验证 emcc）
ENV EMSDK=/emsdk \
	EM_CONFIG=/emsdk/.emscripten \
	PATH=/emsdk:/emsdk/upstream/emscripten:/emsdk/node/22.16.0_64bit/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# 国内 PyPI 镜像；海外构建传 --build-arg PIP_INDEX_URL=https://pypi.org/simple 即可
ARG PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple

# Pillow/numpy 给 tools/*.py（图集、骨骼导出）；fonttools 给字体子集化；git 给 luamake 的版本探测；
# perl 给 tools/patch_wasm_glue.sh；ninja 是 luamake 的构建后端（缺失时 luamake 报
# subprocess::spawn: No such file or directory）；libatomic1 是 emsdk 里 wasm-opt 的运行库
# （24.04 基底不自带，缺了报 libatomic.so.1: cannot open shared object file）。
RUN apt-get update \
	&& apt-get install -y --no-install-recommends git make ninja-build perl python3 python3-pip \
		ca-certificates libatomic1 libstdc++6 build-essential \
		libgl1-mesa-dev libglu1-mesa-dev libx11-dev libxrandr-dev libxi-dev \
		libxxf86vm-dev libxcursor-dev libasound2-dev libfontconfig1-dev \
	&& rm -rf /var/lib/apt/lists/*
# jammy 的 pip 不认 --break-system-packages（noble 反过来要求），两种写法都试一遍
RUN python3 -m pip install --no-cache-dir --break-system-packages -i "$PIP_INDEX_URL" pillow numpy fonttools \
	|| python3 -m pip install --no-cache-dir -i "$PIP_INDEX_URL" pillow numpy fonttools
RUN emcc --version >/dev/null

# 下游（runtime / resources / site）都按「工程根 = /src」COPY 与执行：
# 少了这行 cwd 会是 /，export_rig.py 的 ROOT 推出 /，--src assets 与快照目录
# 变成同一个文件（SameFileError），runtime 的 `cd /src/3rd/soluna` 也会找不到目录。
WORKDIR /src

# emcc 编 soluna 时会按需拉 emdawnwebgpu port（remote port，从 GitHub releases 下 ~30MB）。
# 它落在 /emsdk/upstream/emscripten/cache/ports —— 而这个目录属于 runtime 里那条
# `luamake -compiler emcc` 的层：只要 3rd/ 变了那层就重建，port 又得从 GitHub 重下，
# 网络一抖整轮构建就废（典型报错 RemoteDisconnected / Connection timed out）。
# 在 toolchain 层预取一次：这层只依赖 emsdk 镜像，改源码/子模块都不会让它失效。
# 重试是为了活过 GitHub 的偶发断连；port 自带 SHA512 校验，下坏了会自己报错。
# 必须留在 toolchain（而不是 dev 分支）：runtime / resources 都 FROM toolchain，
# 放进 dev 等于白预取，runtime 重建时照样联网。
# 完全离线时：把已有镜像里的 cache/ports/{emdawnwebgpu,emdawnwebgpu.*.zip} 拷进
# emsdk 镜像 commit 成新 tag，再 --build-arg EMSDK_IMAGE=<tag> 构建。
RUN set -eu; \
	for i in 1 2 3 4 5 6 7 8; do \
		if echo 'int port_probe;' | emcc --use-port=emdawnwebgpu -x c - -c -o /tmp/port-probe.o; then \
			break; \
		fi; \
		echo "emdawnwebgpu port 预取失败（第 $i 次），5s 后重试" >&2; \
		sleep 5; \
	done; \
	rm -f /tmp/port-probe.o; \
	test -d /emsdk/upstream/emscripten/cache/ports/emdawnwebgpu

# ---- 开发/测试工具容器：不 COPY 源码，运行时挂载仓库 ----
# 只给 tools/dev.sh 用；不参与 Web 产物，也不替代 native 运行环境。
# openssl 给 tests/tls，pkg-config 给可选的 make engine。
FROM toolchain AS dev
RUN apt-get update \
        && apt-get install -y --no-install-recommends openssl pkg-config \
        && rm -rf /var/lib/apt/lists/*
CMD ["bash"]

# 下面按「改什么才重编什么」切成四个阶段（都从 toolchain 分叉，输入互不重叠）：
#   runtime   3rd/                     native + emcc 编 soluna（最慢，十几分钟量级）
#   side      clibs/ + make.lua       extlua side module（pvzmat.wasm）
#   resources data/ + assets/ + tools  配表/图集/音频/骨骼
#   site      src/ + gen/ + build/    站点壳 vite 打包 → nginx
# 以前是一段 COPY . . 后按序跑完，改一行 Lua 也会把 wasm 重编一遍；拆开后
# 改 src/ 只重跑 site，改素材只重跑 resources + site。

# ---- wasm 运行时：只依赖 3rd/（与 Lua、素材、clibs 无关）----
FROM toolchain AS runtime
COPY 3rd ./3rd
COPY patches ./patches
COPY tools/patch_wasm_glue.sh tools/patch_wasm_glue.sh

# 宿主是 submodule 检出时，3rd/*/.git 是指向 .git/modules/… 的文件，而构建上下文里没有
# 那个目录（.dockerignore 也排除了 .git），luamake 里的 git 调用会直接 fatal。
# 统一删掉，后面用 git init 出来的仓。
RUN find . -name .git -prune -exec rm -rf {} +

# 子模块没检出时 luamake 会在很难懂的地方报错，这里提前拦一道
RUN test -f 3rd/soluna/3rd/lua/lua.h -a -f 3rd/soluna/bin/luamake-bin/bin/linux/luamake \
	|| { echo "3rd/ 子模块未检出：先跑 make setup" >&2; exit 1; }

# 引擎本地补丁与 make engine-patches 使用同一批文件。
# 上下文里的 3rd/ 可能已带着开发机打好的补丁，
# 也可能没打，所以两边都要试（--reverse --check 能过 = 已打过）。
RUN set -eu; \
	for p in patches/soluna/*.patch; do \
		[ -f "$p" ] || continue; \
		ab="$PWD/$p"; \
		if git -C 3rd/soluna apply --reverse --check "$ab" 2>/dev/null; then \
			echo "engine-patches: $p 已在构建上下文里"; \
		else \
			git -C 3rd/soluna apply "$ab"; \
			echo "engine-patches: $p 已应用"; \
		fi; \
	done

# 与 3rd/soluna/.github/actions/soluna 同样的顺序——先编一版 native soluna，
# 再跑 -compiler emcc。native 这版不是为了运行：luamake 把 lua 脚本编成 .h（lua2c）时
# spawn 的是 bin/linux/release/lua（emcc 构建里 runlua 用 osbindir），不先编出来，
# emcc 阶段会在 [57/130] 集体 FAILED: subprocess::spawn: No such file or directory。
RUN chmod +x 3rd/soluna/bin/luamake-bin/bin/linux/luamake \
	3rd/soluna/bin/sokol-tools-bin/bin/linux/sokol-shdc \
	&& cd 3rd/soluna \
	&& ./bin/luamake-bin/bin/linux/luamake -mode release soluna

RUN cd /src/3rd/soluna \
	&& ./bin/luamake-bin/bin/linux/luamake -mode release -compiler emcc

# 收集运行时并修 emcc 4.x 胶水里的 setBindGroup（不修浏览器里必崩）
RUN set -eu; \
	test -f 3rd/soluna/bin/emcc/release/soluna.wasm; \
	mkdir -p /out/runtime; \
	cp 3rd/soluna/bin/emcc/release/* /out/runtime/; \
	sh tools/patch_wasm_glue.sh /out/runtime/soluna.js

# ---- extlua side module（材质 + 网络桥）：工程根 make.lua 只编 clibs/，不碰引擎 ----
# 产物 bin/wasm/pvzmat.wasm 由 website 的 prepare-runtime 打进游戏清单。
FROM runtime AS side
COPY make.lua ./make.lua
COPY clibs ./clibs
RUN cd /src \
	&& ./3rd/soluna/bin/luamake-bin/bin/linux/luamake -mode release -compiler emcc \
	&& test -f bin/wasm/pvzmat.wasm

# ---- 配表/图集/音频/骨骼：依赖配表、黏土原画、资源快照和战斗单位清单 ----
# 产物在 gen/ 与 build/（.dockerignore 里的同名目录会被覆盖）。
FROM toolchain AS resources
RUN apt-get update && apt-get install -y --no-install-recommends imagemagick
COPY 3rd/soluna/3rd/lua ./3rd/soluna/3rd/lua
COPY art/clay ./art/clay
COPY src/battle/units.lua src/battle/rules.lua src/battle/traits.lua ./src/battle/
COPY Makefile ./Makefile
COPY tools ./tools
COPY data ./data
COPY assets ./assets
RUN MAGICK_THREAD_LIMIT=1 make clay-assets && python3 tools/pack_audio.py
COPY src ./src
RUN make font audit-font

FROM ${NODE_IMAGE} AS site
ARG NPM_REGISTRY=https://registry.npmmirror.com
WORKDIR /src
RUN npm install -g pnpm@10.33.0 --registry=$NPM_REGISTRY

# 站点依赖单独一层，改 Lua / 素材不会重装。
COPY platform/web/package.json platform/web/package.json
RUN cd platform/web && pnpm install --reporter=silent --registry=$NPM_REGISTRY

# prepare:runtime 读的是仓库根布局，这里只搬它要的目录
COPY main.game main.game
COPY src src
# src/save.lua 运行期 require "3rd.jsonlua.json"（纯 Lua 库，自包含单文件）
COPY 3rd/jsonlua/json.lua 3rd/jsonlua/json.lua
COPY platform/web platform/web
COPY platform/branding platform/branding
COPY --from=resources /src/gen gen
COPY --from=resources /src/build/fonts build/fonts
COPY --from=resources /src/assets/audio assets/audio
# 首屏加载页背景图：站点壳在 soluna 启动前就要显示，由 prepare-runtime 拷进 public/loading/
COPY --from=resources /src/build/clay/backgrounds/client/scenes/Day.webp assets/backgrounds/client/scenes/Day.webp
COPY --from=resources /src/build/atlas build/atlas
# 分层清单（哪些文件进 boot、哪些后台预取）：prepare-runtime 读它生成 manifest.json
COPY --from=resources /src/build/stream_plan.json build/stream_plan.json
COPY --from=resources /src/build/audio build/audio
COPY --from=side /src/bin/wasm bin/wasm
COPY --from=runtime /out/runtime /opt/runtime

# web 侧两个曾经的降级（骨骼镜像、联机）现在都由 extlua side module 提供：
# pvzmat.wasm 由 side 阶段构建，main.ts 用 cpath=/bin/wasm/?.wasm 加载，
# 模块内的 extlua_init 注册骨骼材质、圆角材质与 soluna.netjs。
# 因此 main.game 的 extlua_* 行必须保留，这里拦一道防止回退。
RUN grep -Fxq 'extlua_preload : pvzmat' main.game \
	&& grep -Fxq 'extlua_material : { perspective_quad sdf_rrect }' main.game

ENV SOLUNA_RUNTIME_DIR=/opt/runtime
RUN cd platform/web && pnpm run build

FROM ${NODE_IMAGE} AS official-site
WORKDIR /out
COPY website/index.html website/style.css ./
COPY platform/branding/icon.svg ./
COPY --from=resources /src/build/clay/backgrounds/client/scenes/Day.webp art/lawn.webp
COPY --from=resources /src/build/clay/cards/PeaShooter.png art/pea.png
COPY --from=resources /src/build/clay/cards/SunFlower.png art/sunflower.png
COPY --from=resources /src/build/clay/cards/WallNut.png art/wallnut.png
COPY --from=resources /src/build/clay/cards/GatlingPea.png art/gatling.png
COPY --from=resources /src/build/clay/cards/BucketZombie.png art/bucket.png
COPY --from=resources /src/build/clay/cards/NormalZombie.png art/zombie.png
COPY --from=site /src/platform/web/dist/ ./play/
# 隔离头覆盖全站，试玩页和资源路径随产物迁到 /play/。
RUN sed '/^\/\*/!s|^/|/play/|' play/_headers > _headers && unlink play/_headers

FROM scratch AS web-dist
COPY --from=official-site /out/ /

FROM ${NGINX_IMAGE}
COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=site /src/platform/web/dist /usr/share/nginx/html
EXPOSE 8080
