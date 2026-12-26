UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)

ifeq ($(UNAME_S),Darwin)
  ifeq ($(UNAME_M),arm64)
    LUAMAKE := bin/luamake-bin/bin/osx_arm64/luamake
  else
    LUAMAKE := bin/luamake-bin/bin/osx/luamake
  endif
  ENGINE := bin/macos/release/soluna
else ifeq ($(UNAME_S),Linux)
  ifeq ($(UNAME_M),aarch64)
    LUAMAKE := bin/luamake-bin/bin/linux_arm64/luamake
  else
    LUAMAKE := bin/luamake-bin/bin/linux/luamake
  endif
  ENGINE := bin/linux/release/soluna
else ifneq ($(findstring MINGW,$(UNAME_S)),)
  LUAMAKE := bin/luamake-bin/bin/win32/luamake.exe
  ENGINE := bin/windows/release/soluna.exe
endif

# 图集/立绘等脚本要 Pillow；宿主机上常出现「系统 python3 有、brew python3 没有」，
# 所以自动挑一个能 import PIL 的解释器（都挑不到就退回 python3，由脚本自己报错）。
# 需要同时有 PIL 与 numpy：atlas_plan/export_rig 用前者，seam_scan/anim_review 用后者。
# 只探测 PIL 会让 `make seam-verify` 这类门禁在干净机器上直接 ModuleNotFoundError。
PYTHON ?= $(shell for p in python3 python3.14 python3.13 python3.12 python3.11 /opt/homebrew/bin/python3.14 /usr/bin/python3; do $$p -c "import PIL, numpy" 2>/dev/null && { echo $$p; break; }; done)
ifeq ($(PYTHON),)
  PYTHON := python3
endif
CC ?= cc
# 宿主测试统一用 soluna 自带的 Lua（当前 5.5.1），与引擎内嵌版本一致。
# 不依赖系统 lua / lua5.4-dev：首次 make test 会编出 build/bin/lua。
LUA_SRC := 3rd/soluna/3rd/lua
HOST_LUA := build/bin/lua$(if $(findstring MINGW,$(UNAME_S)),.exe,)
LUA_INC_TEST ?= $(LUA_SRC)
comma := ,
LUA_HOST_CFLAGS := $(if $(filter Darwin,$(UNAME_S)),-DLUA_USE_MACOSX,$(if $(findstring MINGW,$(UNAME_S)),-DLUA_USE_WINDOWS,-DLUA_USE_LINUX))
LUA_HOST_LDFLAGS := $(if $(filter Linux,$(UNAME_S)),-Wl$(comma)-E,)
LUA_HOST_LIBS := -lm $(if $(filter Linux,$(UNAME_S)),-ldl,)
LUA_HOST_SRCS := $(filter-out $(LUA_SRC)/onelua.c $(LUA_SRC)/ltests.c $(LUA_SRC)/lua.c,$(wildcard $(LUA_SRC)/*.c))
NETLIB_EXT := $(if $(filter Darwin,$(UNAME_S)),dylib,$(if $(findstring MINGW,$(UNAME_S)),dll,so))
# 仅 lsocket-test 使用：宿主 lua 进程导出 lua_*，链接 dylib 时允许未定义。
# 游戏用的 lsocket 是 extlua 模块，自带 API 替身，不需要该参数。
NETLIB_LDFLAGS := $(if $(filter Darwin,$(UNAME_S)),-undefined dynamic_lookup,)
LSOCKET_SRC := 3rd/lsocket/lsocket.c
ifneq (,$(findstring MINGW,$(UNAME_S)))
  NET_LIBS := -lws2_32
  TLS_LIBS := -lbcrypt -lws2_32
  NATIVE_MODULE_LDFLAGS := -static-libgcc
  LSOCKET_SRC += 3rd/lsocket/win_compat.c
  # lsocket 自带 inet_ntop，避免新版 SDK 同时声明同名 Winsock 函数。
  LSOCKET_CFLAGS := -D_WIN32_WINNT=0x0502
else
  NET_LIBS :=
  TLS_LIBS :=
endif

.PHONY: setup setup-dev deps host-lua engine engine-patches web-ext lsocket lsocket-test tls tls-test font audit-font data assets rigs facing-layers atlas-report atlas-projection audit-atlas audit-assets assets-prune assets-update audit-stream stream-packs test test-match verify verify-levels parity test-ws test-http test-web test-hub test-tls hub autotest run web web-dev web-dist deploy dev-build dev-test dev-verify dev-make dev-shell dev-down dev-clean all clean status audit-rigs audit-visuals audit-content units perf anim-review seam-scan seam-verify

all: data assets rigs

setup:
	sh tools/setup_dev.sh --submodules-only

# 一键初始化开发环境（Linux / macOS）：submodule、Python 依赖、引擎、资源、网络模块。
# 选项透传：make setup-dev ARGS="--skip-engine --minimal"
setup-dev:
	sh tools/setup_dev.sh $(ARGS)

deps:
	@$(PYTHON) -c "import PIL; print('Pillow', PIL.__version__)"
	@$(PYTHON) -c "import fontTools; print('fonttools', fontTools.version)"

# 宿主 Lua：用引擎同一份源码编出 build/bin/lua（不写 3rd/）。
# -Wl,-E 让可执行文件导出 lua_*，否则 lsocket.so 加载时报 undefined symbol。
host-lua: $(HOST_LUA)

$(HOST_LUA): $(LUA_SRC)/lua.c $(LUA_HOST_SRCS) $(wildcard $(LUA_SRC)/*.h)
	@mkdir -p $(dir $@)
	$(CC) -O2 -std=c99 $(LUA_HOST_CFLAGS) $(LUA_HOST_LDFLAGS) -o $@ \
		$(LUA_SRC)/lua.c $(LUA_HOST_SRCS) $(LUA_HOST_LIBS)

# 引擎本地补丁：patches/soluna/*.patch 按名字顺序打到 3rd/soluna，幂等（打得上的才打）。
# 约定：补丁只增不改（不碰 submodule 指针），上游合入后删掉文件并同步 patches/soluna/README.md。
SOLUNA_PATCHES := $(sort $(wildcard patches/soluna/*.patch))

engine-patches:
	@for p in $(SOLUNA_PATCHES); do \
		abs="$(CURDIR)/$$p"; \
		name=$$(basename "$$p"); \
		if git -C 3rd/soluna apply --reverse --check "$$abs" 2>/dev/null; then \
			echo "engine-patches: $$name 已应用"; \
		elif git -C 3rd/soluna apply --check "$$abs"; then \
			git -C 3rd/soluna apply "$$abs" && echo "engine-patches: $$name 已应用"; \
		else \
			echo "engine-patches: $$name 既打不上也已打过：先查 3rd/soluna 工作区" >&2; \
			exit 1; \
		fi; \
	done

engine: engine-patches
	cd 3rd/soluna && chmod +x $(LUAMAKE) bin/sokol-tools-bin/bin/*/sokol-shdc 2>/dev/null || true
	cd 3rd/soluna && ./$(LUAMAKE) -mode release soluna
	$(MAKE) pvzmat

# Web(wasm) 版一键启动：构建镜像 + 起容器。参数透传，如
#   make web WEB_ARGS="--detach --port 8080"
#   make web WEB_ARGS="--no-build"           # 已有镜像时直接跑
web:
	sh tools/run_web.sh $(WEB_ARGS)

# 开发模式：不重建镜像，仓库里的 src/ gen/ build/atlas … 直接挂进 nginx，
# 改完存盘刷浏览器即可（新增/删除文件时用 WEB_ARGS="--watch"）。
#   make web-dev WEB_ARGS="--port 8080"
web-dev:
	sh tools/run_web.sh --dev $(WEB_ARGS)

# Docker 开发/测试容器（tools/dev.sh）：固定 Ubuntu 24.04 工具链，跑无头测试与
# Web 开发；不替代 native GUI（容器里没有 Metal/GLX，玩本体用 ./run.sh）。
#   make dev-test / make dev-verify
#   make dev-make ARGS="test-tls"        # 任意 make 目标
#   make dev-build / dev-shell / dev-down / dev-clean
# build/bin 与 build/lib/test 在容器里用 tmpfs 覆盖，宿主的平台产物不会被污染。
dev-build:
	sh tools/dev.sh build

dev-test:
	sh tools/dev.sh test $(ARGS)

dev-verify:
	sh tools/dev.sh verify $(ARGS)

dev-make:
	sh tools/dev.sh make $(ARGS)

dev-shell:
	sh tools/dev.sh shell

dev-down:
	sh tools/dev.sh down

dev-clean:
	sh tools/dev.sh clean

# 产出官网和 /play/ 试玩，使用与 CI 相同的 Docker web-dist 导出阶段。
# 国内拉镜像慢时：make web-dist DOCKERHUB=docker1.hanxi.cc
web-dist:
	@command -v docker >/dev/null 2>&1 || { echo "需要 docker：站点产物由镜像里的 Dockerfile 生成" >&2; exit 1; }
	rm -rf website/dist
	docker buildx build --build-arg DOCKERHUB=$(if $(DOCKERHUB),$(DOCKERHUB),docker.io) --target web-dist --output type=local,dest=website/dist .
	@test -f website/dist/_headers && test -f website/dist/play/index.html

# 发布到 Cloudflare Workers（wrangler.jsonc 里 assets = website/dist）。
# 没配 CI 时的手动路径：先 npx wrangler@4 login（浏览器 OAuth，token 只落本机），
# 再 make deploy；仓库里的自动部署用 Actions + 同名 token（见 website/README.md）。
deploy:
	@(test -f website/dist/_headers && test -f website/dist/play/index.html) || $(MAKE) web-dist
	@command -v npx >/dev/null 2>&1 || { echo "需要 Node.js/npx（wrangler 靠它跑）" >&2; exit 1; }
	@npx --yes wrangler@4 whoami >/dev/null 2>&1 || { echo "未登录 Cloudflare：先执行 npx wrangler@4 login" >&2; exit 1; }
	npx --yes wrangler@4 deploy

# wasm 侧 extlua side module：骨骼及圆角材质 + 浏览器网络桥。
# 需要 emsdk（emcc）在 PATH；产物 bin/wasm/pvzmat.wasm 由 website 打进游戏清单。
web-ext: engine-patches
	cd 3rd/soluna && chmod +x $(LUAMAKE) bin/sokol-tools-bin/bin/*/sokol-shdc 2>/dev/null || true
	cd 3rd/soluna && ./$(LUAMAKE) -mode release -compiler emcc
	./3rd/soluna/$(LUAMAKE) -mode release -compiler emcc

# 骨骼用的 extlua 材质模块（自建，不走上游 sample）。
# 来源：抄 3rd/soluna/extlua/extlua_sample.c，改一处：perspective_quad 的
#   几何缩放 scale_x/scale_y（soluna 核心只有单标量缩放）。
# 上游的 extlua.c / materialapi.c 直接编入，机制变动自动跟随；不动 submodule 内容。
ifeq ($(UNAME_S),Darwin)
  SHADER_SLANG := metal_macos
  ifeq ($(UNAME_M),arm64)
    SHDC := 3rd/soluna/bin/sokol-tools-bin/bin/osx_arm64/sokol-shdc
  else
    SHDC := 3rd/soluna/bin/sokol-tools-bin/bin/osx/sokol-shdc
  endif
else ifneq ($(findstring MINGW,$(UNAME_S)),)
  SHADER_SLANG := hlsl4
  SHDC := 3rd/soluna/bin/sokol-tools-bin/bin/win32/sokol-shdc.exe
else
  SHADER_SLANG := glsl430
  ifeq ($(UNAME_M),aarch64)
    SHDC := 3rd/soluna/bin/sokol-tools-bin/bin/linux_arm64/sokol-shdc
  else
    SHDC := 3rd/soluna/bin/sokol-tools-bin/bin/linux/sokol-shdc
  endif
endif

PVZMAT_GEN := build/gen/pvzmat

pvzmat:
	@mkdir -p build/lib $(PVZMAT_GEN)
	chmod +x $(SHDC) 2>/dev/null || true
	$(SHDC) --input clibs/pvzmat/perspective_quad.glsl --output $(PVZMAT_GEN)/perspective_quad.glsl.h --slang $(SHADER_SLANG) --format sokol
	$(CC) -O2 -fPIC -shared $(NATIVE_MODULE_LDFLAGS) \
		-I3rd/soluna/3rd/lua -I3rd/soluna/extlua -I3rd/soluna/3rd -I$(PVZMAT_GEN) \
		-o build/lib/pvzmat.$(NETLIB_EXT) \
		clibs/pvzmat/pvz_material.c 3rd/soluna/extlua/materialapi.c 3rd/soluna/extlua/extlua.c

# 通用网络模块：lsocket（MIT，cloudwu/lsocket submodule）。编成 extlua 外部模块：
# 并入 soluna 的 lua API 替身（extlua.c），运行期由 socket.lua 按需加载，
# 不依赖引擎导出 lua_* 符号，引擎保持上游原样。
# 目录约定：3rd/ 只放 vendored 上游，我们自己的 C 模块与包装放 clibs/。
lsocket:
	@mkdir -p build/lib
	$(CC) -O2 -fPIC -shared $(NATIVE_MODULE_LDFLAGS) $(LSOCKET_CFLAGS) -I3rd/soluna/3rd/lua -I3rd/lsocket -o build/lib/lsocket.$(NETLIB_EXT) \
		$(LSOCKET_SRC) clibs/lsocket/lsocket_extlua.c 3rd/soluna/extlua/extlua.c $(NET_LIBS)

# TLS（mbedTLS，Apache-2.0）：编成 extlua 外部模块，tls.c 复用 lsocket 的 raw socket。
# macOS/Linux 直接 -shared；MinGW 额外链 bcrypt（mbedTLS entropy）与 ws2_32。
MBEDTLS_SRC := $(wildcard 3rd/mbedtls/library/*.c)
TLS_INC := -I3rd/mbedtls/include

tls:
	@mkdir -p build/lib
	$(CC) -O2 -fPIC -shared $(NATIVE_MODULE_LDFLAGS) $(TLS_INC) -I3rd/soluna/3rd/lua -o build/lib/tls.$(NETLIB_EXT) \
		clibs/tls/tls.c clibs/tls/tls_extlua.c $(MBEDTLS_SRC) 3rd/soluna/extlua/extlua.c $(TLS_LIBS)

# 宿主 lua 自测用普通 C 模块（require "tls"）
tls-test:
	@mkdir -p build/lib/test
	$(CC) -O2 -fPIC -shared $(TLS_INC) -I$(LUA_INC_TEST) -o build/lib/test/tls.$(NETLIB_EXT) \
		clibs/tls/tls.c $(MBEDTLS_SRC) $(NETLIB_LDFLAGS) $(TLS_LIBS)

# 用 soluna 自带 Lua 头编译普通 C 模块，供 make test-ws 在宿主 lua 下直接 require
lsocket-test:
	@mkdir -p build/lib/test
	$(CC) -O2 -fPIC -shared $(LSOCKET_CFLAGS) -I$(LUA_INC_TEST) -I3rd/lsocket -o build/lib/test/lsocket.$(NETLIB_EXT) $(LSOCKET_SRC) $(NETLIB_LDFLAGS) $(NET_LIBS)

# runtime 字库：完整 Noto 源字体 → build/fonts（只保留 src/ 与配表实际用字）。
# 新增文案后重跑；缺字直接报错，避免上线后方框。
font:
	$(PYTHON) tools/subset_font.py

# 字库过期门禁：已构建的字库必须覆盖「当前」文案。make font 只在你手动跑时更新，
# 改了 i18n/配表却忘了重跑，线上就是某个汉字变方框（源字体是完整的，肉眼才能发现）。
# 不读 charset.txt，直接比产物 cmap；缺字会打印来源文件。
audit-font:
	$(PYTHON) tools/subset_font.py --check

data: font
	$(PYTHON) tools/gen_data.py

# 构建口径：默认全量清单（468 植物 / 105 僵尸 = 573 套，覆盖 297 关实体闭包的 95%）。
# 只打最小清单（快、产物小）时 ASSETS_MINIMAL=1，但关卡里绝大多数实体
# 会没有骨架/立绘：场上隐形、卡面留白（见 AGENTS.md「实体在关卡里隐形」）。
ASSET_SRC ?= assets
ASSETS_MINIMAL ?= 0
FULL_MANIFEST ?= tools/manifest/rig_entities.full.json
# 交付模式：stream = 启动只拿 boot（Web 默认）；all = 启动拿全部。
# 启动开关只写进 stream.lua / stream_plan.json 一份口径，Lua 与站点壳各读它。
STREAM_MODE ?= stream
# 小包预置：前 N 关（播放序）用到的包标 initial，手机端只把 initial 打进安装包
INITIAL_LEVELS ?= 0
# 递归变量：等 ASSET_SRC / FULL_MANIFEST 定稿后在 recipe 展开时求值。
# 清单或骨架快照缺失时退回小清单，保证没有素材的机器仍能构建。
FULL_OK = $(if $(filter 1,$(ASSETS_MINIMAL)),,$(if $(and $(wildcard $(FULL_MANIFEST)),$(wildcard $(ASSET_SRC)/anim-rigs)),1))
ATLAS_BUILD_ARGS = $(if $(FULL_OK),--manifest $(FULL_MANIFEST) --rig-src $(ASSET_SRC)/anim-rigs --sprite-dir $(ASSET_SRC)/anim-parts)
STREAM_BUILD_ARGS = --mode $(STREAM_MODE) --initial-levels $(INITIAL_LEVELS)
RIG_BUILD_ARGS = $(if $(FULL_OK),--manifest $(FULL_MANIFEST) --rig-dir $(ASSET_SRC)/anim-rigs --parts-dir $(ASSET_SRC)/anim-parts)
# 图集打包按页并行（包与包之间不共享状态）；默认取 CPU 核数，ATLAS_JOBS=1 退回串行
ATLAS_JOBS ?= 0

# 图集：正式切片按「装载时机」分包（build/atlas/<包名>.dl）：cards 单包，
# 战斗素材按 297 关首用顺序切成 battle_00..（Web 边玩边下的下载单元）；
# 菜单/选关/HUD 等 UI 已自绘，不再打包 ui 切片。
# 同时按屏幕尺寸裁分辨率并产出 gen/data/atlas.lua、gen/data/stream.lua（门控口径）、
# build/atlas/entity_bundles.json（骨架归属）、build/stream_plan.json（站点清单 + mode/initial）
# 与 build/atlas/parts_plan.json。引擎没有卸载 API，总量必须在构建期定死
# （docs/issue-atlas-page-waste.md、docs/asset-streaming.md）。
assets: font
	$(PYTHON) tools/facing_layers.py
	$(PYTHON) tools/atlas_plan.py $(ATLAS_BUILD_ARGS) $(STREAM_BUILD_ARGS) --jobs $(ATLAS_JOBS)
	$(PYTHON) tools/pack_audio.py

# 骨骼动画：导出 gen/rigs，部件贴图走 assets 阶段生成的 battle.dl（需先 make assets）
rigs:
	$(PYTHON) tools/export_rig.py $(RIG_BUILD_ARGS) $(FULL_SYNC_ARGS)

# 竖版方向美术切层：把 assets/fx/facing 的静态方向图切成可动层（build/facing +
# gen/data/facing_layers.lua），必须在 atlas_plan 之前跑（层图也要进图集）
facing-layers:
	$(PYTHON) tools/facing_layers.py $(ARGS)

# 图集预算：只估算不写文件
atlas-report:
	$(PYTHON) tools/atlas_plan.py --report $(ARGS)

# 全量：清单里的 573 个实体（468 植物 + 105 僵尸）。
# 仓库内 572 套骨架与其引用的部件贴图已随仓库提交在 assets/ 下，默认源是工程内快照；
# 要从网页版工作区刷新快照时传 ASSET_SRC=../public/assets（会顺带回写 assets/）。
# 源即工程内快照时不再回写（自己拷自己会报 SameFileError）；指向外部工作区时
# 让 export_rig 把清单引用到的 rig/部件同步进 assets/。
FULL_SYNC_ARGS := $(shell test "$(abspath $(ASSET_SRC))" = "$(CURDIR)/assets" || echo --src $(ASSET_SRC))
assets-full: font
	$(PYTHON) tools/refs_manifest.py --rig-src $(ASSET_SRC)/anim-rigs \
		--out $(FULL_MANIFEST) --write
	$(PYTHON) tools/atlas_plan.py --manifest $(FULL_MANIFEST) \
		--rig-src $(ASSET_SRC)/anim-rigs --sprite-dir $(ASSET_SRC)/anim-parts \
		--jobs $(ATLAS_JOBS)
	$(PYTHON) tools/export_rig.py --manifest $(FULL_MANIFEST) $(FULL_SYNC_ARGS) \
		--rig-dir $(ASSET_SRC)/anim-rigs --parts-dir $(ASSET_SRC)/anim-parts

# 全量骨架投影：仓库内是被引用的 572 套骨架；更大范围可指外部 anim-rigs
ATLAS_SRC ?= $(ASSET_SRC)/anim-rigs
atlas-projection:
	$(PYTHON) tools/atlas_plan.py --report --all-rigs --rig-src $(ATLAS_SRC)

# 显存门禁：当前清单的估算上限（常驻 VRAM，含每包尾页浪费）
# 全量实测 21 页 ≈ 336MB，所以上限放到 512。
AUDIT_VRAM_MB ?= 512
# 全量清单随仓库提交，但骨架/贴图在工程外：外界目录不在时按默认小清单算，门禁照样能跑。
audit-atlas:
	$(PYTHON) tools/atlas_plan.py --report --assert-mb $(AUDIT_VRAM_MB) \
		$(ATLAS_BUILD_ARGS) $(ARGS)

.PHONY: test-render
test-render: host-lua
	$(PYTHON) tools/check_render.py $(HOST_LUA)

test: host-lua
	$(PYTHON) tests/atlas.py
	$(HOST_LUA) tests/run.lua
	$(HOST_LUA) tests/content.lua
	$(HOST_LUA) tests/modes.lua
	$(HOST_LUA) tests/planting.lua
	$(HOST_LUA) tests/zombies.lua
	$(HOST_LUA) tests/save.lua
	$(HOST_LUA) tests/god.lua
	$(HOST_LUA) tests/god_scene.lua
	$(HOST_LUA) tests/scenes.lua
	$(HOST_LUA) tests/app.lua
	$(HOST_LUA) tests/display.lua
	$(HOST_LUA) tests/portrait_world.lua
	$(HOST_LUA) tests/portrait_overlay.lua
	$(HOST_LUA) tests/portrait_parity.lua
	$(HOST_LUA) tests/touch_targets.lua
	$(HOST_LUA) tests/portrait_gates.lua
	$(HOST_LUA) tests/boot.lua
	$(HOST_LUA) tests/host.lua
	$(HOST_LUA) tests/stream.lua
	$(HOST_LUA) tests/ui.lua
	$(MAKE) test-render
	$(HOST_LUA) tests/audio.lua
	$(HOST_LUA) tests/mechanics_instant.lua
	$(HOST_LUA) tests/mechanics_projectiles.lua
	$(HOST_LUA) tests/mechanics_sleep.lua
	$(HOST_LUA) tests/mechanics_tags.lua
	$(HOST_LUA) tests/mechanics_cold.lua
	$(HOST_LUA) tests/interaction.lua
	$(HOST_LUA) tests/meta.lua
	$(HOST_LUA) tests/match_scene.lua

# 机制覆盖率：一次性效果族、弹道族、tag 消费与 world 分派必须 0 未覆盖。
audit-mechanics: host-lua
	$(HOST_LUA) tools/audit_mechanics.lua

# 297 关构建 + 各跑 1800 tick（零 GUI）；目标 ≤ 2s，实测约 1.3s
verify-levels: host-lua
	$(HOST_LUA) tests/levels.lua

# 一键门禁：内容/视觉/图集/显存/关卡冒烟/帧同步/联机全绿才算过
# 需要先 make data assets rigs；test-match 会自己起房间服。
# audit-font 排在最前：先验上一次构建的字库，再 make font 重建，否则这道门禁恒过。
verify:
	$(MAKE) audit-font
	$(MAKE) font
	$(MAKE) test
	$(MAKE) audit-mechanics
	$(MAKE) verify-levels
	$(MAKE) audit-content
	$(MAKE) audit-assets
	$(MAKE) audit-visuals
	$(MAKE) audit-atlas
	$(MAKE) audit-stream
	$(MAKE) audit-rigs
	$(MAKE) test-match

# 流式分包门禁：每个包的 .dl/页图/骨架表都在磁盘上，297 关引用到的有骨架实体
# 都分到了包，且 gen/data/stream.lua 与 build/stream_plan.json 两份口径一致
# （Web 边玩边下漏配即隐形）
audit-stream: host-lua
	$(HOST_LUA) tools/check_stream.lua

# 手机小包 / 应用内更新：把站点 manifest 拆成「首包」与「更新包」
# PACK=small（前 N 关小包，需 INITIAL_LEVELS>0）/ PACK=full（整包，无更新包）/ auto
# 需先 (cd platform/web && pnpm run prepare:runtime)；口径不成立时直接报错
PACK ?= auto
stream-packs:
	python3 tools/stream_pack.py --package $(PACK)

audit-rigs: host-lua
	$(HOST_LUA) tools/audit_rigs.lua

# 素材快照门禁：assets/ 只应保留构建引用闭包内的文件（指纹 + 未引用检测）
# 素材升级后：make assets-prune → make assets-update，再跑 verify。
audit-assets:
	$(PYTHON) tools/check_assets.py

assets-prune:
	$(PYTHON) tools/check_assets.py --prune

assets-update:
	$(PYTHON) tools/check_assets.py --update

# 占位资源门禁：统计 src 里的彩色 quad，基线只减不增（P2 起逐项换成正式切片）
audit-visuals:
	$(PYTHON) tools/check_visuals.py

# 配表覆盖率门禁：JSON 层 + 生成层（297 关 / 482 植物 / 121 僵尸 / 19 场景）
audit-content: host-lua
	$(PYTHON) tools/check_data.py
	$(HOST_LUA) tests/content.lua

# 关卡台账：297 关的口径/构成/逐关速览 -> docs/parity-levels.md
parity: host-lua
	$(HOST_LUA) tools/report_levels.lua

# 实体台账：482 植物 + 121 僵尸的骨架/立绘/数值齐备度 -> docs/units-ledger.md
units:
	$(PYTHON) tools/report_units.py

# 帧时间基准：起窗口跑一关，读 [STATE] 里的 cpu/avg/max（需沙箱外运行）
perf:
	$(PYTHON) tools/bench.py

# 骨骼动画可视化审核：逐帧渲染 + 自动挑可疑帧，产物在 build/review/
# 用法: make anim-review [KEYS="SunFlower NormalZombie"] [ARGS="--fps 30 --zoom 4"]
anim-review: host-lua
	LUA="$(CURDIR)/$(HOST_LUA)" $(PYTHON) tools/anim_review.py $(KEYS) $(ARGS)

# 叶尖缝（部件叠压暗线）：列候选 / 验收白名单里的部件对
# 用法: make seam-scan | make seam-verify [KEYS="SunFlower PeaShooter"]
# 成因与验收见 docs/anim-review.md「叶尖缝」
seam-scan:
	$(PYTHON) tools/seam_scan.py --scan $(ARGS)

seam-verify:
	$(PYTHON) tools/seam_scan.py --verify $(KEYS)

# 联机帧同步：房间服协议（Python）+ 双客户端真跑一局并对齐哈希（Lua）
# 宿主 lua 走 build/lib/test 下的普通 C 模块，干净克隆首次会自动编
test-match: host-lua lsocket-test
	LUA="$(CURDIR)/$(HOST_LUA)" sh tools/run_match_test.sh

# WebSocket 客户端自测（本地 echo server）
test-ws: host-lua lsocket-test
	LUA="$(CURDIR)/$(HOST_LUA)" sh tools/run_ws_test.sh

# HTTP 客户端：纯函数单测 + 本地 echo server 集成测试
test-http: host-lua lsocket-test
	LUA="$(CURDIR)/$(HOST_LUA)" sh tools/run_http_test.sh

# Web 桥：Lua 适配层（假 netjs）。浏览器侧(side module 里的 EM_JS + C 队列)
# 需要 emcc 构建，单测覆盖不到，由 make web-ext + Docker 启动日志验证。
test-web: host-lua
	$(HOST_LUA) tests/net/web.lua

# 调试 hub：HTTP 端点 + WS 双向链路
test-hub: host-lua lsocket-test
	LUA="$(CURDIR)/$(HOST_LUA)" $(PYTHON) tests/hub/test_http.py

# TLS：本地自签 CA + https/wss 集成
test-tls: host-lua tls-test lsocket-test
	LUA="$(CURDIR)/$(HOST_LUA)" $(PYTHON) tests/tls/test_tls.py

# 调试 hub：游戏连入上报 state，可下发 cmd（WS + HTTP 同端口）
hub:
	$(PYTHON) tools/debug_hub.py

# 后台自动验收：启动游戏窗口，读 [STATE] 调试通道断言关卡里程碑（不截图）
# 用法：make autotest                             # 默认 1018，约 3 分钟（scale=4）
#       make autotest ARGS="--stage 1034 --timeout 240"
# IZ 关（1xx）不作“通关”门禁：自动打法不等于玩家决策，见 docs/iz-balance.md
autotest: host-lua
	LUA="$(CURDIR)/$(HOST_LUA)" $(PYTHON) tools/autotest.py $(ARGS)

run:
	./run.sh

status:
	@echo "engine : 3rd/soluna/$(ENGINE)"
	@ls -l 3rd/soluna/$(ENGINE) 2>/dev/null || echo "  (not built, run make engine)"
	@echo "gen    : $$(ls gen/data 2>/dev/null | wc -l | tr -d ' ') files data, $$(ls gen/rigs 2>/dev/null | wc -l | tr -d ' ') rigs"
	@echo "build  : $$(find build -type f 2>/dev/null | wc -l | tr -d ' ') files"

clean:
	rm -rf gen build

.PHONY: lantern
lantern: data host-lua
	$(PYTHON) tools/lantern_art.py build/lantern
	$(PYTHON) tools/facing_layers.py --lantern build/lantern
	$(PYTHON) tools/atlas_plan.py --lantern build/lantern --manifest build/lantern/manifest.json $(STREAM_BUILD_ARGS) --jobs $(ATLAS_JOBS)
	$(PYTHON) tools/export_rig.py --manifest build/lantern/manifest.json --rig-dir build/lantern/anim-rigs --parts-dir build/lantern/anim-parts --gameplay-manifest $(FULL_MANIFEST)
	$(HOST_LUA) tests/lantern.lua

.PHONY: clay clay-assets
clay-assets: data host-lua
	$(PYTHON) tools/clay_preview.py
	$(PYTHON) tools/facing_layers.py --lantern build/clay
	$(PYTHON) tools/atlas_plan.py --lantern build/clay --manifest build/clay/manifest.json $(STREAM_BUILD_ARGS) --jobs $(ATLAS_JOBS)
	$(PYTHON) tools/export_rig.py --manifest build/clay/manifest.json --rig-dir build/clay/anim-rigs --parts-dir build/clay/anim-parts --gameplay-manifest $(FULL_MANIFEST)

clay: clay-assets
	$(HOST_LUA) tests/lantern.lua
	$(HOST_LUA) tests/clay.lua
	$(HOST_LUA) tests/clay_rig.lua
