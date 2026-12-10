# 上游 extlua 符号问题：答复与结论

> 状态：已答复，结论是原判断有误，代码已改为 extlua 外部模块加载，引擎回到官方 pin。

## 上游答复

> 推荐是外部加载，而不是编进引擎。我没法复现你的问题，我本地是可以正常启动的（Linux/macOS/WASM）
> 网络库可以看看我这个例子 <https://github.com/yuchanns/geometry-wars-online/blob/main/src/websocket.c>
> 云风最先支持的就是 Windows 。。。

## 结论：不是引擎的问题

soluna 的 extlua 机制**不要求引擎导出 `lua_*` 符号**：

- `extlua/extlua.c` 由 `gen.lua` 从 `lua.h` / `lauxlib.h` 自动生成，为每个 Lua C API
  提供本地替身（模块内自包含）；
- 函数指针表由引擎 `src/external.c` 的 `init_extraspace` 写入 `lua_getextraspace`；
- 模块在 `extlua_init` 里调用 `luaapi_init()` 取表，之后所有 `lua_*` 调用都在模块内部解析。

所以官方 `sample.so` 在 release 构建（`-fvisibility=hidden`、exe 无导出符号）下本来就是可用的。

### 实测证据（上游 6722911，macOS arm64，release）

```sh
nm -g bin/macos/release/soluna | grep -c ' _lua'
# 0

./bin/macos/release/soluna test/extlua.game
# ... [INFO ]( start ) Hello World From Sample

# 把 lsocket 按 websocket.c 的方式包装（extlua_init + luaapi_init + luaL_Reg），
# 并把 extlua/extlua.c 编进 .so 后：
nm -u lsocket.so | grep -c lua
# 0

./bin/macos/release/soluna test/lsocket.game
# ... [INFO ]( start ) LSOCKET_OK   table
```

### 原问题真正的成因

`3rd/lsocket/lsocket.c` 是**标准 Lua C 模块**（`#include "lua.h"`，链接时
`-undefined dynamic_lookup`），运行时要求宿主可执行文件导出 `lua_*`。在 release 引擎上
自然报 `undefined symbol: lua_*`。这与 extlua 机制无关，换成 extlua 模块形态即可。

## 已落地整改

| 位置 | 改动 |
| --- | --- |
| `3rd/lsocket/lsocket_extlua.c` | 新增包装层：导出 `extlua_init`，注册 `lsocket → luaopen_lsocket` |
| `Makefile`（`lsocket` 目标） | 编入 `3rd/soluna/extlua/extlua.c` 与包装层，去掉 `-undefined dynamic_lookup` |
| `src/net/socket.lua` | 游戏内经 `soluna.extlua.load` 按需加载；宿主 lua 用 `build/lib/test` 的普通模块 |
| `.gitmodules` / submodule | 回到官方 `cloudwu/soluna`，pin `6722911` |

`make lsocket` 产物的验收标准：`nm -u build/lib/lsocket.dylib | grep lua` 为空。

## 分支清理

两个 fork 分支都不再保留，本地已删除，引擎与上游 `6722911` 完全一致：

- `fix/extlua-symbols`（af1ea21）：`lua_src` 设 `visibility = "default"`、Linux 加
  `-rdynamic`、CI 检查 `luaL_setfuncs` 导出并跑 extlua 冒烟测试 —— 已证明不必要；
- `fix/startup-error-log`（71aaca5）：`src/entry.c` 启动失败打印 stderr —— 不再提 PR，
  启动错误维持上游原样（静默）。

若之前已把分支推到 fork 远端（`hanxi/soluna`），可在 GitHub 上删除对应远端分支。

## 本机注意

`bin/sokol-tools-bin/bin/osx_arm64/sokol-shdc` 在某些 macOS 上会被 AMFI 静默 kill，
可临时用 x86_64 版本替代（见 `docs/network.md`）。这属于本机工具链问题，不提交。