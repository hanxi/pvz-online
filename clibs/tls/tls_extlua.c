/* tls_extlua.c —— 把 clibs/tls/tls.c 包装成 soluna 的 extlua 外部模块。
 *
 * 与 clibs/lsocket/lsocket_extlua.c 同一套：编译时一并编入 3rd/soluna/extlua/extlua.c，
 * 模块运行时经 package.loadlib + soluna.extlua.load 按需加载。
 */
#include <lua.h>
#include <lauxlib.h>

LUA_API void luaapi_init(lua_State *L);
int luaopen_tls(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

EXTLUA_EXPORT int
extlua_init(lua_State *L) {
    luaapi_init(L);
    luaL_Reg modules[] = {
        { "soluna.tls", luaopen_tls },
        { NULL, NULL },
    };
    luaL_newlib(L, modules);
    return 1;
}
