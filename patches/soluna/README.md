# soluna 本地补丁

上游 pin 是 `899cca4`（`add solid/noalpha pipeline`）。目前有两个补丁：

| 文件 | 作用 | 状态 |
| --- | --- | --- |
| `0003-miniaudio-vorbis.patch` | `src/audio.c` 编入 stb_vorbis，让 `.ogg` 能被解码 | **在用** |
| `0004-web-msaa.patch` | wasm 构建里 `sapp_desc.sample_count = 4`，让 WebGL 默认帧缓冲开 antialias | **在用** |

打补丁的方式统一是 `make engine-patches`（幂等：`git apply --reverse --check` 能把补丁反着
摘掉就说明已打过，直接跳过），它挂在 `engine` 和 `web-ext` 前面；Docker 构建在
`Dockerfile` 的 `runtime` 阶段用同样的判定再打一次（上下文里可能已带着开发机打好的补丁）。
打完 `git status` 会显示 `3rd/soluna (modified content)`，这是预期状态。

## 当前补丁：`0003-miniaudio-vorbis.patch`

现象：所有平台都没有 BGM/音效，日志只有一行 `[AUDIO] music 失败 menu: Invalid file`
（音效连日志都没有，`audio.play` 用 `pcall` 吞掉了）。

根因在引擎侧，不是素材或站点路径问题：`src/audio.c` 只 `#include "miniaudio.h"`，而
miniaudio 的 Vorbis 解码器要靠 `STB_VORBIS_INCLUDE_STB_VORBIS_H` 已定义才编进来
（见 `miniaudio.h` 的 `MA_HAS_VORBIS`），所以这个构建**只支持 WAV**：
`MA_NO_MP3` / `MA_NO_FLAC` 把另两个内嵌解码器也关了。`.ogg` 走到
`ma_decoder_init_file` 时没有可用后端，返回 `MA_INVALID_FILE`（
`ma_result_description` = "Invalid file"）。文件本身是好的（`OggS` / libVorbis / EOS 完整）。

改法就是 miniaudio 官方配方（stb_vorbis 在 `3rd/miniaudio/extras/` 里，无额外依赖）：

```c
#define STB_VORBIS_HEADER_ONLY
#include "extras/stb_vorbis.c"   // 头：让 MA_HAS_VORBIS 打开
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"
#undef STB_VORBIS_HEADER_ONLY
#include "extras/stb_vorbis.c"   // 实现体：与 miniaudio 同一个 TU
#undef L
#undef R
#undef C
```

最后三行 `#undef` 不是可选项：stb_vorbis 的实现段把声道掩码定义成了 `L` / `R` / `C` 三个
宏，会直接顶掉 `audio.c` 里满屏的 `lua_State *L`，编译报
`expected ')' before numeric constant`。同理，把实现段放进单独的 TU 也行，但那要改
`clibs/soluna/make.lua` 的源文件列表，补丁面更大。

代价：native 的 `audio.o` 776KB → 852KB（+76KB）；wasm 体积增量未单独量（同一段 C 代码）。
播放行为不变：`sounds.dl` 里 bgm 是 `stream : true`，stb_vorbis 的文件拉流模式能直接喂。

## 当前补丁：`0004-web-msaa.patch`

现象：Web 端的圆角/胶囊（以及所有 quad 边缘）有明显的锯齿，每一级台阶正好是
1 个设备像素。

根因不在 UI 侧：`src/ui/theme.lua` 已经把圆角切成逐设备像素的横条，并对左右沿做了
解析覆盖率抗锯齿（1px 半透明边条）——这已经是「轴对齐 quad + 无 MSAA」条件下能做到
的最优。剩下的台阶只能靠硬件覆盖采样解决，而 soluna 的 `sokol_app` 默认
`sample_count = 1`：emscripten 后端拿它算
`attrs.antialias = desc.sample_count > 1`，于是 **Web 的 canvas 默认帧缓冲根本没开
antialias**。

改法只有两处，都在 C 侧：

```c
// src/entry.c 的 sokol_main（只在 wasm 里开）
d.depth_format = SAPP_PIXELFORMAT_NONE;
#if defined(__EMSCRIPTEN__)
	d.sample_count = 4;
#endif

// src/material_util.c 的 util_make_pipeline（所有 pipeline 都走它）
desc->sample_count = sg_query_desc().environment.defaults.sample_count;
```

第二处不是可选项：`sg_apply_pipeline` 会校 `pipeline.sample_count == swapchain.sample_count`
（`VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`），而 `sg_pipeline_desc.sample_count` 默认是 1。
只改第一处，Web 端会拿 1 去画 4x 交换链。取环境默认值对两边都安全：native 环境值仍是 1，
行为不变（sokol_glue 的 `sglue_environment()` 把 `sapp_sample_count()` 带进 `sg_setup`）。

注意点在 WebGL 里只当开关用（sokol_app 只判断 `> 1`，浏览器一般给 4x），所以值写成 4
是语义上的「开」，不是真的指定 4 倍。

**坑**：`sg_image_desc.sample_count` 的默认值也取自 `environment.defaults`，所以 Web 端
如果将来用离屏渲染通道（`soluna.target` / `limage{ color_attachment = true }`），目标会默认
变成 4x MSAA 而 `sg_begin_pass` 又没给 resolve 附件。现在全工程不用离屏通道；真要用的
话，把离屏 image 和对应 pipeline 都显式写 `sample_count = 1`（或补 resolve view）。

native 故意保持 1（`high_dpi` 下 1 设备像素台阶本来就很细）：Metal / GLX 的
`sample_count` 是实打实的 4x 填充率，桌面集成显卡与手机会掉帧。要全平台开就去掉
那段 `#if`，但先把 `make perf` 和手机实测跑一遍。

生效方式：wasm 运行时重新编（`make web-ext` / 重建 Web 镜像）。旧的
`website/public/runtime` 与 Docker 镜像不会自动具备。

## 已上游化的 `0001-spritemgr-repack-coords.patch`（历史）

问题（`76ebe61` 引入，`eaf1577` 未修）：`sprite_bank` 是全局单例（`loader.lua`），
`load` 第二个包时 `pack_sprite` 会把「最后一页」已打包的 rect 一起重排，于是

- `gen_rect_uv` 写成 `(sr->x + 1) << 16 | rect->u`，旧 x 还留在高 16 位，OR 后变成
  `new_x | old_x`；第三次 `load_sprites` 直接 `sprite is out of dst` 崩在 `blit_border`；
- solid 位寄存在 `u` 的 bit31，第一次重排写坐标时被清掉，白块不再留 `+2`，
  `blit_border` 把边框写进邻居。

我们当时的三处改法（独立 `solid` 字段、低 16 位干净重建坐标、`pack_sprite` 取低 16 位）
与上游 `aad3079 bugfix` 等价：`gen_rect_uv` 先 `&= 0xffff` 再 `|= x << 16`，
`solid` 改成 `struct sprite_rect` 里独立的 `uint16_t flags`（`SOLID_MASK` 变 `1`）。
复现过程与逐像素验证见 [docs/issue-texquad-uv-bleed.md](../../docs/issue-texquad-uv-bleed.md)
「上游 eaf1577 复核」与「上游 aad3079 收口」两节。

注意 `aad3079` 重排了 `struct sprite_rect`（`texid` 缩成 `uint16`、新增 `flags`），
所以旧补丁与它不兼容；升级 pin 与删补丁必须同时做。

## 后面的 `899cca4 add solid/noalpha pipeline`（已跟）

`drawmgr` 按 sprite `flags` 分批、默认材质见到 `SPRITE_FLAG_SOLID` 就关 alpha 混合。
本项目不传 `solid`（美术是软边，靠引擎给每个 sprite 顶/左留的 1px 解决），拿不到这个收益，
但它的新增路径对我们无行为影响（不带 solid 时与 `aad3079` 一致，详见
[docs/issue-texquad-uv-bleed.md](../../docs/issue-texquad-uv-bleed.md)「上游 899cca4」一节），
所以跟到它以免和上游 HEAD 分叉。

仍未修：`blit_border` 不复制四个角（issue #127 第 3 点）。不开 `solid` 就无影响。

## 曾经的补丁：`0002-uv-clamp.patch`（已撤销）

内容：`src/texquad.glsl` 片元里把采样点 clamp 到本 sprite 的 texel 中心区间，
消除图集 sprite 边缘的半透明暗边。

撤销原因见 [docs/issue-texquad-uv-bleed.md](../../docs/issue-texquad-uv-bleed.md)：
上游维护者指出 sprite 本就带 alpha，引擎按矩形采样是对的，贴图紧裁就该由数据侧
预留外沿。实测我们的部件图是按 alpha 包围盒紧裁的（66 张里 65 张最外一圈 alpha > 0），
所以改成打包期 extrude（`tools/atlas_plan.py` 的 `PAD`），引擎侧不再改一行。

## 不通过 patch 的改动

骨骼镜像与非均匀缩放用的 `perspective_quad` 材质**不 patch 上游示例**，而是派生到
`clibs/pvzmat/`（抄 `extlua/extlua_sample.c` 后自有维护），由 `make pvzmat` 编成
`build/lib/pvzmat.<ext>`，`main.game` 用 `extlua_preload : pvzmat` 加载。
上游的 `extlua.c` / `materialapi.c` 仍直接编入该模块，机制变动可自动跟随。

## 约定（再加补丁时）

- 不要改 `3rd/` 下的 submodule 内容，补丁放本目录；`Makefile` 的 `engine-patches`
  会自动按文件名顺序打上（幂等），Dockerfile 的 `runtime` 阶段也做同样的事，两处要同步。
- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删除对应文件即可。
  补丁本身尽量小而直白，方便当作上游 PR 提（`0003` 就是这种形态）。
- 改补丁要同时验证「干净工作区能打上」：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```

- 打上补丁后 `git status` 会显示 `3rd/soluna (modified content)`，属正常。
