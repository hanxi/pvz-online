# soluna 本地补丁

上游 `cloudwu/soluna`（pin `eaf1577`）尚未合入的修复。`make engine` 会先跑
`engine-patches` 把它幂等地应用进 `3rd/soluna` 工作区（不改 submodule 的 git 提交）。

| 补丁 | 作用 |
| --- | --- |
| `0001-spritemgr-repack-coords.patch` | 修同页重排时的 UV 坐标污染与 solid 标记丢失 |

## `0001-spritemgr-repack-coords.patch`

`sprite_bank` 是全局单例（`loader.lua`），`load` 第二个包时 `pack_sprite` 会把「最后一页」
已打包的 rect 一起重排，于是：

- `gen_rect_uv` 写成 `(sr->x + 1) << 16 | rect->u`，旧 x 还留在高 16 位，OR 后变成
  `new_x | old_x`；第三次 `load_sprites` 直接 `sprite is out of dst` 崩在 `blit_border`。
  旧代码是干净覆盖（`sr->x << 16 | (sr->w - 1)`），抽成 `gen_rect_uv` 时丢了这一步。
- solid 位寄存在 `u` 的 bit31，第一次重排写坐标时被清掉，白块不再留 `+2`，
  `blit_border` 把边框写进邻居（白块右边界 `255 → 217,139,136`）。

修法只有三处，不动上游的 `+1`/`+2` 偏移与 `texture_size - 1`：`struct sprite_rect` 加独立
`solid` 字段；`gen_rect_uv` 用低 16 位干净重建坐标；`pack_sprite` 里长宽同样取低 16 位。
复现过程与逐像素验证见 [docs/issue-texquad-uv-bleed.md](../../docs/issue-texquad-uv-bleed.md)
「上游 eaf1577 复核」。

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

## 约定

- 只增不改：补丁不涉及协议、不改 submodule 指针；上游合入后删除对应文件即可。
- 改补丁要同时验证「干净工作区能打上」：

  ```sh
  git -C 3rd/soluna apply --check --cached ../../patches/soluna/<name>.patch
  ```

- 打上补丁后 `git status` 会显示 `3rd/soluna (modified content)`，属正常。
