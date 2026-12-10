# 上游 issue 候选：`load_sprites` 每帧只有一个待上传槽位，同帧第二次调用会静默丢纹理

> 状态：**上游已修复**（cloudwu 在 `f5b0ece try to fix #128` 把单闭包换成按 texid 合并的待上传表，
> 同一张贴图后到覆盖先到，`__call` 里一次 `tex:update` 完；issue 已 closed as completed）。
> 本项目 pin 的版本已包含该提交（现为 `aad3079`），原先的「一帧一包」规避已删除（见文末）。

## 一句话

`soluna` 的 `render.lua` 用**一个闭包变量** `update_image` 承接"下一次 present 前要上传的图集页"；
同一帧里第二次 `load_sprites` 会把上一次的闭包**直接覆盖**，前一次的页纹理永远不创建，
引擎不报错。表现是：**画面卡死在第 1~2 帧、无任何 ERROR 日志**。

## 原因（代码引用）

`3rd/soluna/src/service/render.lua:148-172`：

```lua
local update_image                      -- 单个槽位
local new_targets = {}

local function delay_update_image(imgmem)
    function update_image()             -- 直接覆盖上一次的闭包
        local from = imgmem.from
        for i = 1, #imgmem do
            ...
            tex = render.image { width = texture_size, height = texture_size }
            STATE.textures[tid] = tex
            STATE.views[tid] = create_texture_view(tex, texture_size, texture_size)
            tex:update(STATE.transient_buffer, imgmem[i])
        end
        update_image = nil
    end
end
```

`S.load_sprites`（`render.lua:307-325`）每次都调 `delay_update_image(imgmems)`。
而 `frame(count)`（`render.lua:175-181`）每帧只执行一次 `update_image()` 并把它置 nil：

```lua
if update_image then update_image() end
```

于是同一帧内的两次 `load_sprites`：第二次赋值覆盖第一次，`imgmems` 的那批页永不建纹理。

## 最小复现

```lua
soluna.load_sprites "a.dl"     -- 6 页
soluna.load_sprites "b.dl"     -- 7 页，同一帧
-- 修复前：第一帧 present 只有 b 的 7 页被创建；画 a 里的 sprite → STATE.views[texid] 为 nil
-- 修复后：按 texid 合并，13 页全部创建
```

项目内复现/回归：`3rd/soluna/test/load_sprites_multicall.game`（同帧两次 load，第一次跨 3 页，
再画页 0 上的 sprite）——修复前停帧 CPU ~100% 无日志，修复后正常退出。

修复前的本项目实测：主菜单只画 a 包时正常；一旦同帧加载 a+b（13 页）就停在第 1 帧，
CPU 99%、无日志、30 s 不恢复。

## 第二个“约束”：本帧载入的包本帧不能画（已证伪）

当时以为纹理要到 present 才上传，所以“本帧刚 `load_sprites` 的包”同帧画不了。实际帧序是
`start.lua` 的 `frame_cb → submit_batch → render.frame`，而 `render.frame` **开头**就执行
`update_image()`，之后才 `mgr:append` 提交绘制：同一次回调里 `load_sprites` 后立刻 `batch:add`
是合法的（`3rd/soluna/test/same_frame_draw.game` 同帧 load 同帧画，无 sokol 报错、正常退出）。

## 影响（修复前）

- 任何"预载多个图集包"的写法都会踩；包越多越容易踩（不能靠"少加载"规避，只能串行）。
- 静默丢纹理比报错更糟：没有任何日志能定位。

## 建议修法（上游已采用）

把单槽位改成按 `texid` 记录的待上传表（`f5b0ece` 的实际写法）：

```lua
local pending = {}
local function delay_update_image(imgmem)
    pending[#pending + 1] = imgmem
end
-- frame() 开头
for i = 1, #pending do upload(pending[i]) end
pending = {}
```

## 本项目曾经的规避（2026-12-10 已删除）

`src/view/sprites.lua` 曾改成“**一帧一包、下一帧才可用**”：`App:frame` 每帧调一次
`sprites.pump()`，按 `ui → battle → cards` 顺序每帧最多真正加载一个包；`sprites.ready(name)`
只在 `frame_of[name] < frame_no` 时返回 bundle，`get/size` 只给已就绪的包。

上游修好后同一帧连续 `load_sprites` 不再丢页，且同帧载入的纹理同帧可画，于是恢复成
`M.load()` 启动时一次载三包（`[ATLAS]` 实测 ui 0.58s / battle 0.59s / cards 0.02s，
总计约 1.2s 一次性启动），`pump`/`ready`/帧号状态机全部删除。

回退条件：只有退回 `cf34d9f` 及更早的 pin 才需要恢复旧的规避写法。
**注意** 多包还依赖另一个 bug 的修复（`gen_rect_uv` 坐标污染，第二个包起同步抛
`is out of dst`）——与 #128 无关：它靠本地补丁撑过 `eaf1577`，现已随上游 `aad3079` 收口
而删掉补丁（见 [patches/soluna/README.md](../patches/soluna/README.md)）。

## 验证

```
make assets && make rigs
./run.sh                                  # 主菜单
PVZ_SCENE=battle PVZ_DEBUG=1 ./run.sh     # 战斗：应有持续 [STATE]，无 Missing file
PVZ_FRAME_TRACE=1 PVZ_ATLAS_TRACE=1 ./run.sh   # 逐帧打点 + 每个包的载入耗时/精灵数
```

修好后的实测（2026-12-10，Apple Silicon）：`[ATLAS] ui 180 / battle 219 / cards 8`，
三包分别在第 0/1/2 帧载入，帧率恢复到 60 fps，`[STATE] draw=0.09~0.18 logic=0.09~0.15`。
