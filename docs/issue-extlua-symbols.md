# Issue：extlua 能否从 release 构建加载外部 C 模块（已答复）

> 状态：上游已回复，结论与整改见 [upstream-extlua-symbols.md](upstream-extlua-symbols.md)。
> 原始草稿保留在下方作为记录：当时的判断有误 —— 官方 extlua 模块自带 lua API 替身，
> release 构建本来就能加载；失败的是标准 Lua C 模块（lsocket）的接入方式。
>
> 上游回复：
>
> > 推荐是外部加载，而不是编进引擎。我没法复现你的问题，我本地是可以正常启动的（Linux/macOS/WASM）。
> > 网络库可以看看我这个例子 https://github.com/yuchanns/geometry-wars-online/blob/main/src/websocket.c
> > 云风最先支持的就是 Windows 。。。

---

## 原草稿（question）：extlua 能否从 release 构建加载外部 C 模块

> 用法：把「标题」和「正文」复制到 GitHub 新建 issue，标签选 `question`。（已完成，不再需要）

---

## 标题

```
extlua：release 构建下如何加载外部 C 模块？
```

## 正文

### 现象

用 release 构建跑自带的 `test/extlua.game` + `sample.so`，外部模块加载失败
（`undefined symbol: lua_*` / `module 'ext.foobar' not found`）。检查发现 release
二进制没有导出任何 Lua C API 符号：

```sh
$ nm -gU bin/macos/release/soluna | grep -c " _lua"
0
```

macOS arm64 和 Linux x86_64 都是这个结果。

### 复现步骤

```sh
./bin/luamake-bin/<host>/luamake -mode release soluna
./bin/luamake-bin/<host>/luamake -mode release sample
ln -sf bin/<os>/release/sample.so sample.so
./bin/<os>/release/soluna test/extlua.game
```

### 我试过的改法

给 `lua_src` 显式打开符号可见性，`clibs/lua/make.lua`：

```lua
lm:source_set "lua_src" {
	sources = { "onelua.c" },
	-- luamake 默认 visibility = "hidden"
	visibility = "default",
	...
}
```

macOS 上这样改之后 `nm -gU` 能看到 157 个 `_lua*` 符号，`test/extlua.game`
可以正常加载 `sample.so`。Linux 上只改这里还不够，需要链接参数配合，
根目录 `make.lua`：

```lua
lm:exe "soluna" {
	deps = deps,
	-- 让 .so 模块能从可执行文件解析 lua_*
	linux = {
		ldflags = { "-rdynamic" },
	},
	...
}
```

不确定这是不是预期方向，所以先来问一下。

### 想确认的问题

1. `extlua` 的定位是只支持把 C 模块编进引擎，还是也支持运行时从外部
   `.so` / `.dylib` 加载？如果支持后者，release 构建应该怎么用？
2. 官方推荐的外部 C 模块接入方式是什么？我需要接一个网络库，想按官方
   思路来，而不是自己 vendor 进引擎。
3. Windows 平台有没有计划？看代码里 Windows 走的是 dllexport 相关机制，
   和 macOS/Linux 不一样。
4. 如果需要，我可以补充更详细的排查信息或提 PR。