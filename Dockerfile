# 植物大战僵尸复刻 · Web(wasm) 版
#
# 三段式：
#   engine  emscripten/emsdk（与 3rd/soluna 的 CI 同一版本）生成配表/图集/骨骼，并编出
#           soluna.js + soluna.wasm + worker
#   site    node 把运行时与游戏文件打进 website/ 的 vite 站点
#   final   nginx 静态托管，附带 pthread 必需的 COOP/COEP 响应头
#
# 前提：构建上下文里要带已检出的 3rd/ 子模块（engine 阶段不联网 clone）：
#   git submodule update --init --recursive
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

FROM ${UBUNTU_IMAGE} AS engine
COPY --from=emsdk /emsdk /emsdk
# node 目录名随 emsdk 版本变化，升级 EMSDK_IMAGE 时跟着改（构建第一步会验证 emcc）
ENV EMSDK=/emsdk \
	EM_CONFIG=/emsdk/.emscripten \
	PATH=/emsdk:/emsdk/upstream/emscripten:/emsdk/node/22.16.0_64bit/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# 国内 PyPI 镜像；海外构建传 --build-arg PIP_INDEX_URL=https://pypi.org/simple 即可
ARG PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple

# Pillow/numpy 给 tools/*.py（图集、骨骼导出）；git 给 luamake 的版本探测；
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
RUN python3 -m pip install --no-cache-dir --break-system-packages -i "$PIP_INDEX_URL" pillow numpy \
	|| python3 -m pip install --no-cache-dir -i "$PIP_INDEX_URL" pillow numpy
RUN emcc --version >/dev/null

WORKDIR /src
COPY . .

# 宿主是 submodule 检出时，3rd/*/.git 是指向 .git/modules/… 的文件，而构建上下文里没有
# 那个目录（.dockerignore 也排除了 .git），luamake 里的 git 调用会直接 fatal。
# 统一删掉，后面用 git init 出来的仓。
RUN find . -name .git -prune -exec rm -rf {} +

# 子模块没检出时 luamake 会在很难懂的地方报错，这里提前拦一道
RUN test -f 3rd/soluna/3rd/lua/lua.h -a -f 3rd/soluna/bin/luamake-bin/bin/linux/luamake \
	|| { echo "3rd/ 子模块未检出：先跑 git submodule update --init --recursive" >&2; exit 1; }

# 配表/图集/骨骼（无本地引擎补丁：pin 899cca4 已含上游修复，见 patches/soluna/README.md）。
# 产物在 gen/ 与 build/（.dockerignore 里的同名目录会被覆盖）
RUN make data assets rigs

# wasm 运行时：与 3rd/soluna/.github/actions/soluna 同样的顺序——先编一版 native soluna，
# 再跑 -compiler emcc。native 这版不是为了运行：luamake 把 lua 脚本编成 .h（lua2c）时
# spawn 的是 bin/linux/release/lua（emcc 构建里 runlua 用 osbindir），不先编出来，
# emcc 阶段会在 [57/130] 集体 FAILED: subprocess::spawn: No such file or directory。
RUN chmod +x 3rd/soluna/bin/luamake-bin/bin/linux/luamake \
	3rd/soluna/bin/sokol-tools-bin/bin/linux/sokol-shdc \
	&& cd 3rd/soluna \
	&& ./bin/luamake-bin/bin/linux/luamake -mode release soluna

RUN cd /src/3rd/soluna \
	&& ./bin/luamake-bin/bin/linux/luamake -mode release -compiler emcc

# extlua side module（材质 + 网络桥）：工程根 make.lua 只编 clibs/pvzmat，不碰引擎。
# 产物 bin/wasm/pvzmat.wasm 由 website 的 prepare-runtime 打进游戏清单。
RUN cd /src \
	&& ./3rd/soluna/bin/luamake-bin/bin/linux/luamake -mode release -compiler emcc \
	&& test -f bin/wasm/pvzmat.wasm

# 收集运行时并修 emcc 4.x 胶水里的 setBindGroup（不修浏览器里必崩）
RUN set -eu; \
	test -f 3rd/soluna/bin/emcc/release/soluna.wasm; \
	mkdir -p /out/runtime; \
	cp 3rd/soluna/bin/emcc/release/* /out/runtime/; \
	sh tools/patch_wasm_glue.sh /out/runtime/soluna.js

# web 侧两个曾经的降级（骨骼镜像、联机）现在都由 extlua side module 提供：
# pvzmat.wasm 由上面的工程根 luamake 构建，main.ts 用 cpath=/bin/wasm/?.wasm 加载，
# 模块内的 extlua_init 同时注册 ext.material.perspective_quad 与 soluna.netjs。
# 因此 main.game 的 extlua_* 行必须保留，这里拦一道防止回退。
RUN grep -q '^extlua_preload : pvzmat' main.game \
	&& grep -q '^extlua_material : perspective_quad' main.game

FROM ${NODE_IMAGE} AS site
ARG NPM_REGISTRY=https://registry.npmmirror.com
RUN npm install -g pnpm@10.33.0 --registry=$NPM_REGISTRY

WORKDIR /src
# prepare:runtime 读的是仓库根布局，这里只搬它要的目录
COPY --from=engine /src/main.game main.game
COPY --from=engine /src/src src
COPY --from=engine /src/gen gen
# src/save.lua 运行期 require "3rd.jsonlua.json"（纯 Lua 库，自包含单文件）
COPY --from=engine /src/3rd/jsonlua/json.lua 3rd/jsonlua/json.lua
COPY --from=engine /src/assets/fonts assets/fonts
COPY --from=engine /src/build/atlas build/atlas
COPY --from=engine /src/build/audio build/audio
COPY --from=engine /src/bin/wasm bin/wasm
COPY --from=engine /out/runtime /opt/runtime
COPY website website

ENV SOLUNA_RUNTIME_DIR=/opt/runtime
RUN cd website \
	&& pnpm install --reporter=silent --registry=$NPM_REGISTRY \
	&& pnpm run build

FROM ${NGINX_IMAGE}
COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=site /src/website/dist /usr/share/nginx/html
EXPOSE 8080
