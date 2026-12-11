# soluna 本地补丁

**当前没有补丁。** 上游 pin 是 `899cca4`（`add solid/noalpha pipeline`，其中 `aad3079 bugfix` 对应
[issue #127](https://github.com/cloudwu/soluna/issues/127)），我们原先那份
`0001-spritemgr-repack-coords.patch` 修的两个 bug 都已进上游，因此删除。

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

## 约定（今后要再加补丁时）

- 不要改 `3rd/` 下的 submodule 内容，补丁放本目录，并在 `Makefile` 里恢复一个
  `engine-patches` 目标（幂等：`git apply --reverse --check` 通过就跳过）挂到 `engine` 前。
- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删除对应文件即可。
- 改补丁要同时验证「干净工作区能打上」：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```

- 打上补丁后 `git status` 会显示 `3rd/soluna (modified content)`，属正常。
