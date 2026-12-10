/* lsocket_extlua.c
 *
 * 把 lsocket 包装成 soluna 的 extlua 外部模块。
 *
 * 编译时需一并编入 3rd/soluna/extlua/extlua.c：那份文件为每个 Lua C API
 * 生成本地替身，`luaapi_init` 从 lua_State 的 extraspace 取出引擎注入的
 * 函数指针表。因此模块不依赖可执行文件导出 lua_* 符号，release 构建
 * （-fvisibility=hidden）也能加载。
 *
 * 运行时由 src/net/socket.lua 经 package.loadlib + soluna.extlua.load 按需加载。
 */
#include <lua.h>
#include <lauxlib.h>

LUA_API void luaapi_init(lua_State *L);
int luaopen_lsocket(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

EXTLUA_EXPORT int
extlua_init(lua_State *L) {
	luaapi_init(L);
	luaL_Reg modules[] = {
		{ "lsocket", luaopen_lsocket },
		{ NULL, NULL },
	};
	luaL_newlib(L, modules);
	return 1;
}