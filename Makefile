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
LUA_INC_TEST ?= /opt/homebrew/include/lua5.4
NETLIB_EXT := $(if $(filter Darwin,$(UNAME_S)),dylib,$(if $(findstring MINGW,$(UNAME_S)),dll,so))
# 仅 lsocket-test 使用：宿主 lua 进程导出 lua_*，链接 dylib 时允许未定义。
# 游戏用的 lsocket 是 extlua 模块，自带 API 替身，不需要该参数。
NETLIB_LDFLAGS := $(if $(filter Darwin,$(UNAME_S)),-undefined dynamic_lookup,)
ifneq (,$(findstring MINGW,$(UNAME_S)))
  NET_LIBS := -lws2_32
  TLS_LIBS := -lbcrypt -lws2_32
else
  NET_LIBS :=
  TLS_LIBS :=
endif

.PHONY: setup deps engine web-ext lsocket lsocket-test tls tls-test data assets rigs atlas-report atlas-projection audit-atlas audit-assets assets-prune assets-update test test-match verify verify-levels parity test-ws test-http test-web test-hub test-tls hub autotest run web all clean status audit-rigs audit-visuals audit-content units perf anim-review seam-scan seam-verify

all: data assets rigs

setup:
	GIT_CONFIG_GLOBAL=/dev/null git submodule update --init --recursive

deps:
	@$(PYTHON) -c "import PIL; print('Pillow', PIL.__version__)"

# 不再有本地引擎补丁：#127 的 spritemgr 坐标污染/solid 标记丢失已由上游 aad3079 修好，
# solid/noalpha 管线（899cca4）之后 pin 就落在上游 HEAD，无需额外的 git apply 步骤。
engine:
	cd 3rd/soluna && chmod +x $(LUAMAKE) bin/sokol-tools-bin/bin/*/sokol-shdc 2>/dev/null || true
	cd 3rd/soluna && ./$(LUAMAKE) -mode release soluna
	$(MAKE) pvzmat

# Web(wasm) 版一键启动：构建镜像 + 起容器。参数透传，如
#   make web WEB_ARGS="--detach --port 8080"
#   make web WEB_ARGS="--no-build"           # 已有镜像时直接跑
web:
	sh tools/run_web.sh $(WEB_ARGS)

# wasm 侧 extlua side module：骨骼镜像材质 + 浏览器网络桥（PVZ 专用，不进引擎）。
# 需要 emsdk（emcc）在 PATH；产物 bin/wasm/pvzmat.wasm 由 website 打进游戏清单。
web-ext:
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
	$(CC) -O2 -fPIC -shared \
		-I3rd/soluna/3rd/lua -I3rd/soluna/extlua -I3rd/soluna/3rd -I$(PVZMAT_GEN) \
		-o build/lib/pvzmat.$(NETLIB_EXT) \
		clibs/pvzmat/pvz_material.c 3rd/soluna/extlua/materialapi.c 3rd/soluna/extlua/extlua.c

# 通用网络模块：lsocket（MIT，cloudwu/lsocket submodule）。编成 extlua 外部模块：
# 并入 soluna 的 lua API 替身（extlua.c），运行期由 socket.lua 按需加载，
# 不依赖引擎导出 lua_* 符号，引擎保持上游原样。
# 目录约定：3rd/ 只放 vendored 上游，我们自己的 C 模块与包装放 clibs/。
lsocket:
	@mkdir -p build/lib
	$(CC) -O2 -fPIC -shared -I3rd/soluna/3rd/lua -I3rd/lsocket -o build/lib/lsocket.$(NETLIB_EXT) \
		3rd/lsocket/lsocket.c clibs/lsocket/lsocket_extlua.c 3rd/soluna/extlua/extlua.c $(NET_LIBS)

# TLS（mbedTLS，Apache-2.0）：编成 extlua 外部模块，tls.c 复用 lsocket 的 raw socket。
# macOS/Linux 直接 -shared；MinGW 额外链 bcrypt（mbedTLS entropy）与 ws2_32。
MBEDTLS_SRC := $(wildcard 3rd/mbedtls/library/*.c)
TLS_INC := -I3rd/mbedtls/include

tls:
	@mkdir -p build/lib
	$(CC) -O2 -fPIC -shared $(TLS_INC) -I3rd/soluna/3rd/lua -o build/lib/tls.$(NETLIB_EXT) \
		clibs/tls/tls.c clibs/tls/tls_extlua.c $(MBEDTLS_SRC) 3rd/soluna/extlua/extlua.c $(TLS_LIBS)

# 宿主 lua 自测用普通 C 模块（require "tls"）
tls-test:
	@mkdir -p build/lib/test
	$(CC) -O2 -fPIC -shared $(TLS_INC) -I$(LUA_INC_TEST) -o build/lib/test/tls.$(NETLIB_EXT) \
		clibs/tls/tls.c $(MBEDTLS_SRC) $(NETLIB_LDFLAGS) $(TLS_LIBS)

# 用系统 Lua 头编译一份普通 C 模块，供 make test-ws 在宿主 lua 下直接 require
lsocket-test:
	@mkdir -p build/lib/test
	$(CC) -O2 -fPIC -shared -I$(LUA_INC_TEST) -I3rd/lsocket -o build/lib/test/lsocket.$(NETLIB_EXT) 3rd/lsocket/lsocket.c $(NETLIB_LDFLAGS) $(NET_LIBS)

data:
	$(PYTHON) tools/gen_data.py

# 构建口径：默认全量清单（453 植物 / 102 僵尸 = 555 套，覆盖 297 关实体闭包的 92%）。
# 只打 M1 的五个小样（快、产物小）时 ASSETS_MINIMAL=1，但关卡里绝大多数实体
# 会没有骨架/立绘：场上隐形、卡面留白（见 AGENTS.md「实体在关卡里隐形」）。
ASSET_SRC ?= assets
ASSETS_MINIMAL ?= 0
FULL_MANIFEST ?= tools/manifest/rig_entities.full.json
# 递归变量：等 ASSET_SRC / FULL_MANIFEST 定稿后在 recipe 展开时求值。
# 清单或骨架快照缺失时退回小清单，保证没有素材的机器仍能构建。
FULL_OK = $(if $(filter 1,$(ASSETS_MINIMAL)),,$(if $(and $(wildcard $(FULL_MANIFEST)),$(wildcard $(ASSET_SRC)/anim-rigs)),1))
ATLAS_BUILD_ARGS = $(if $(FULL_OK),--manifest $(FULL_MANIFEST) --rig-src $(ASSET_SRC)/anim-rigs --sprite-dir $(ASSET_SRC)/anim-parts)
RIG_BUILD_ARGS = $(if $(FULL_OK),--manifest $(FULL_MANIFEST) --rig-dir $(ASSET_SRC)/anim-rigs --parts-dir $(ASSET_SRC)/anim-parts)

# 图集：正式切片按装载时机分成 ui/battle/cards 三个包（build/atlas/*.dl），
# 同时按屏幕尺寸裁分辨率并产出 gen/data/atlas.lua 与 build/atlas/parts_plan.json。
# 引擎没有图集卸载 API，包数与总量必须在构建期定死（docs/issue-atlas-page-waste.md）。
assets:
	$(PYTHON) tools/atlas_plan.py $(ATLAS_BUILD_ARGS)
	$(PYTHON) tools/pack_audio.py

# 骨骼动画：导出 gen/rigs，部件贴图走 assets 阶段生成的 battle.dl（需先 make assets）
rigs:
	$(PYTHON) tools/export_rig.py $(RIG_BUILD_ARGS) $(FULL_SYNC_ARGS)

# 图集预算：只估算不写文件
atlas-report:
	$(PYTHON) tools/atlas_plan.py --report $(ARGS)

# 全量：297 关真正引用的 551 个实体（449 植物 + 102 僵尸）。
# 554 套骨架与其引用到的部件贴图已随仓库提交在 assets/ 下，默认源是工程内快照；
# 要从网页版工作区刷新快照时传 ASSET_SRC=../public/assets（会顺带回写 assets/）。
# 源即工程内快照时不再回写（自己拷自己会报 SameFileError）；指向外部工作区时
# 让 export_rig 把清单引用到的 rig/部件同步进 assets/。
FULL_SYNC_ARGS := $(shell test "$(abspath $(ASSET_SRC))" = "$(CURDIR)/assets" || echo --src $(ASSET_SRC))
assets-full:
	$(PYTHON) tools/refs_manifest.py --rig-src $(ASSET_SRC)/anim-rigs \
		--out $(FULL_MANIFEST) --write
	$(PYTHON) tools/atlas_plan.py --manifest $(FULL_MANIFEST) \
		--rig-src $(ASSET_SRC)/anim-rigs --sprite-dir $(ASSET_SRC)/anim-parts
	$(PYTHON) tools/export_rig.py --manifest $(FULL_MANIFEST) $(FULL_SYNC_ARGS) \
		--rig-dir $(ASSET_SRC)/anim-rigs --parts-dir $(ASSET_SRC)/anim-parts

# 全量骨架投影（P5 排期依据）：仓库内是 554 套被引用骨架；更大范围可指外部 anim-rigs
ATLAS_SRC ?= $(ASSET_SRC)/anim-rigs
atlas-projection:
	$(PYTHON) tools/atlas_plan.py --report --all-rigs --rig-src $(ATLAS_SRC)

# 显存门禁：当前清单的估算上限（常驻 VRAM，含每包尾页浪费）
# 全量 551 实体实测 18+3+8 = 29 页 ≈ 464MB，所以上限放到 512。
AUDIT_VRAM_MB ?= 512
# 全量清单随仓库提交，但骨架/贴图在工程外：外界目录不在时按默认小清单算，门禁照样能跑。
audit-atlas:
	$(PYTHON) tools/atlas_plan.py --report --assert-mb $(AUDIT_VRAM_MB) \
		$(ATLAS_BUILD_ARGS) $(ARGS)

test:
	lua tests/run.lua
	lua tests/content.lua
	lua tests/modes.lua
	lua tests/save.lua
	lua tests/scenes.lua
	lua tests/host.lua

# 297 关构建 + 各跑 1800 tick（零 GUI）；目标 ≤ 2s，实测约 1.3s
verify-levels:
	lua tests/levels.lua

# 一键门禁：内容/视觉/图集/显存/关卡冒烟/帧同步/联机全绿才算过
# 需要先 make data assets rigs；test-match 会自己起房间服。
verify:
	$(MAKE) test
	$(MAKE) verify-levels
	$(MAKE) audit-content
	$(MAKE) audit-assets
	$(MAKE) audit-visuals
	$(MAKE) audit-atlas
	$(MAKE) audit-rigs
	$(MAKE) test-match

audit-rigs:
	lua tools/audit_rigs.lua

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
audit-content:
	$(PYTHON) tools/check_data.py
	lua tests/content.lua

# 关卡台账：297 关的口径/构成/逐关速览 -> docs/parity-levels.md
parity:
	lua tools/report_levels.lua

# 实体台账：482 植物 + 121 僵尸的骨架/立绘/数值齐备度 -> docs/units-ledger.md
units:
	$(PYTHON) tools/report_units.py

# 帧时间基准：起窗口跑一关，读 [STATE] 里的 cpu/avg/max（需沙箱外运行）
perf:
	$(PYTHON) tools/bench.py

# 骨骼动画可视化审核：逐帧渲染 + 自动挑可疑帧，产物在 build/review/
# 用法: make anim-review [KEYS="SunFlower NormalZombie"] [ARGS="--fps 30 --zoom 4"]
anim-review:
	$(PYTHON) tools/anim_review.py $(KEYS) $(ARGS)

# 叶尖缝（部件叠压暗线）：列候选 / 验收白名单里的部件对
# 用法: make seam-scan | make seam-verify [KEYS="SunFlower PeaShooter"]
# 成因与验收见 docs/anim-review.md「叶尖缝」
seam-scan:
	$(PYTHON) tools/seam_scan.py --scan $(ARGS)

seam-verify:
	$(PYTHON) tools/seam_scan.py --verify $(KEYS)

# 联机帧同步：房间服协议（Python）+ 双客户端真跑一局并对齐哈希（Lua）
# 宿主 lua 走 build/lib/test 下的普通 C 模块，干净克隆首次会自动编
test-match: lsocket-test
	sh tools/run_match_test.sh

# WebSocket 客户端自测（本地 echo server）
test-ws: lsocket-test
	sh tools/run_ws_test.sh

# HTTP 客户端：纯函数单测 + 本地 echo server 集成测试
test-http: lsocket-test
	sh tools/run_http_test.sh

# Web 桥：Lua 适配层（假 netjs）。浏览器侧(side module 里的 EM_JS + C 队列)
# 需要 emcc 构建，单测覆盖不到，由 make web-ext + Docker 启动日志验证。
test-web:
	lua tests/net/web.lua

# 调试 hub：HTTP 端点 + WS 双向链路
test-hub: lsocket-test
	$(PYTHON) tests/hub/test_http.py

# TLS：本地自签 CA + https/wss 集成
test-tls: tls-test lsocket-test
	$(PYTHON) tests/tls/test_tls.py

# 调试 hub：游戏连入上报 state，可下发 cmd（WS + HTTP 同端口）
hub:
	$(PYTHON) tools/debug_hub.py

# 后台自动验收：启动游戏窗口，读 [STATE] 调试通道断言关卡里程碑（不截图）
# 用法：make autotest                             # 默认 1018，约 3 分钟（scale=4）
#       make autotest ARGS="--stage 1034 --timeout 240"
# IZ 关（1xx）不作“通关”门禁：自动打法不等于玩家决策，见 docs/iz-balance.md
autotest:
	$(PYTHON) tools/autotest.py $(ARGS)

run:
	./run.sh

status:
	@echo "engine : 3rd/soluna/$(ENGINE)"
	@ls -l 3rd/soluna/$(ENGINE) 2>/dev/null || echo "  (not built, run make engine)"
	@echo "gen    : $$(ls gen/data 2>/dev/null | wc -l | tr -d ' ') files data, $$(ls gen/rigs 2>/dev/null | wc -l | tr -d ' ') rigs"
	@echo "build  : $$(find build -type f 2>/dev/null | wc -l | tr -d ' ') files"

clean:
	rm -rf gen build