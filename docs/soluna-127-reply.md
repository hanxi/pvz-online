在 `bf26cfc` 上，[创建图集页](https://github.com/cloudwu/soluna/blob/bf26cfc/src/service/render.lua#L326)时把 `image.new(w, h)` 改成 `image.new(w, h, nil)`，暗边就消失了。省略第三个参数时也应该清零吗？

```lua
local image = require "soluna.image"
image.new(64, 64, ("\255"):rep(64 * 64 * 4))
collectgarbage("collect")
image.new(64, 64):write("omit.png")
image.new(64, 64, nil):write("nil.png")
```

Linux 下跑了 20 次，`omit.png` 都有白色残留，`nil.png` 始终全透明。复现取决于内存复用。

[`image_new`](https://github.com/cloudwu/soluna/blob/bf26cfc/src/image.c#L344-L367) 先压入 userdata 再读第 3 个参数。只传两个参数时，它把新建的 userdata 当成输入，执行了自拷贝。把 `lua_type(L, 3)` 提到 `lua_newuserdatauv` 之前，复测两张图都全透明。
