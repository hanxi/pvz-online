# 同帧多次 load_sprites 丢页，画到即卡死

pin `cf34d9f`，macOS / Metal，`texture_size : 2048`（一页 16MB）。

同一帧第二次 `load_sprites` 覆盖掉第一次的上传任务：第一次跨 k 页时 page 0…k-2 永不 `image.new`、
永不上传，sprite 的 texid 已指向它们。画到这些 sprite 时进程停在该帧、CPU ~100%、没有任何错误日志、
不退出（`sample` 看主线程在信号处理里自旋）。

## 原因

`src/service/render.lua` 用**单个闭包变量**承接待上传的页（源码里挂着 `-- todo: update mutiple images`）：

```lua
local function delay_update_image(imgmem)
    function update_image()             -- 第二次调用直接覆盖
        for i = 1, #imgmem do ... tex:update(STATE.transient_buffer, imgmem[i]) end
        update_image = nil
    end
end
-- frame() 每帧只执行一次：if update_image then update_image() end
```

丢页的 sprite 绘制时 texid 恒 ≥ 0（`src/drawmgr.c` 从 bank rect 取），`views[texid]` 为 nil，
而 `src/material_default.c` 不判 nil：

```c
struct texture_view *tv = (struct texture_view *)lua_touserdata(L, 4);
m->bind->bindings.views[VIEW_tex] = tv->view;
sg_apply_pipeline(tv->premultiplied ? m->premultiplied : m->pip);
```

触发条件是**前一次跨 ≥2 页**，不是「同帧两次」本身：两批 sprite 都挤在最后一页时不会丢。
`pack_sprite` 只把最后一页已有 rect + 新 rect 重排回同一页，装不下才 `++texture_n`，所以也不会
按调用次数新开页（连续 pack 3 次仍 pages=1，装满 9 个后才溢出到第 2 页）。

## 复现

两个文件放 `test/` 下：80² 图集，10 个 32×32（连 1px 边距占 33×33，一页 4 个）占 3 页，同帧再 load 一次，
然后画落在页 0 的那个。

`multi_load.game`

```
texture_size : 80
width : 320
height : 200
background : 0x101820
entry : multi_load.lua
```

`multi_load.lua`

```lua
local soluna = require "soluna"

local SZ = 32
local function solid(r, g, b)
	return string.rep(string.pack("BBBB", r, g, b, 255), SZ * SZ)
end

soluna.preload {
	{ filename = "@w", content = solid(255, 255, 255), w = SZ, h = SZ },
}

local desc = {}
for i = 1, 10 do
	desc[i] = { name = "M" .. i, filename = "@w" }
end
local a = soluna.load_sprites(desc)                                 -- 页 0..2
local b = soluna.load_sprites { { name = "N1", filename = "@w" } }   -- 同帧第二次，只建页 2

local DRAW_LOST = true    -- 改成 false：不画页 0/1 上的 sprite，程序应正常退出

local args = ...
local batch = args.batch
local app = require "soluna.app"

local callback = {}

function callback.frame(count)
	batch:layer(3, 20, 20)
	batch:add(b.N1, 0, 0)            -- 页 2：第二次调用确实创建
	if DRAW_LOST then
		batch:layer(3, 120, 20)
		batch:add(a.M1, 0, 0)    -- 页 0：从未创建
	end
	batch:layer()
	if count >= 2 then
		app.close_window()
	end
end

return callback
```

```sh
cd test && ../bin/<platform>/release/soluna multi_load.game
```

| `DRAW_LOST` | 结果 |
| --- | --- |
| `false` | 2 帧后正常退出 |
| `true` | 卡在第 1 帧，CPU ~100%，12 s 无日志，需手动终止 |

`load_sprites` 本身不报错，第二次调用返回的 id 也正常，问题只在画到丢失页时暴露。

## 修法

待上传页攒成队列，帧首逐条消费。

## 附带代价（不是诉求）

每次 load 都把最后一页整页重排重传。实测（2048² 页、64×64、961 个/页）：空页装 1 个 0.2–0.4 ms，
页上约 300 个时追加 1 个 ≈ 1.3 ms，页上 911 个时 ≈ 4.4 ms；个位数调用合计毫秒级，不需要为它改引擎。
调用次数多时构建期合成一个 `.dl` 即可（现有 API 直接支持）。

## 上游现状

#60 已定下「打包上传、暂不提供卸载」；本 issue 只针对上面的单槽位丢页。
