/* web side module 的统一 extlua 入口。
 *
 * native 的 pvzmat 提供骨骼镜像和圆角材质；wasm 下网络桥也必须是 side module
 * （浏览器回调要进主线程、消息要走 C 侧队列），所以把材质和网络桥注册进同一个
 * extlua 入口，main.game 仍然只写 extlua_preload : pvzmat，不需要区分平台。
 *
 * 只在 -compiler emcc 的构建里编入；native 的 build/lib/pvzmat.so 由
 * pvz_material.c 自己的 extlua_init 提供入口。
 */
#include <lua.h>
#include <lauxlib.h>

#if defined(__EMSCRIPTEN__)

void luaapi_init(lua_State *L);
void materialapi_init(lua_State *L);
int luaopen_ext_material_perspective_quad(lua_State *L);
int luaopen_ext_material_sdf_rrect(lua_State *L);
int luaopen_soluna_netjs(lua_State *L);

#define WEB_EXPORT __attribute__((visibility("default")))

WEB_EXPORT int
extlua_init(lua_State *L) {
	luaapi_init(L);
	materialapi_init(L);
	luaL_Reg modules[] = {
		{ "ext.material.perspective_quad", luaopen_ext_material_perspective_quad },
		{ "ext.material.sdf_rrect", luaopen_ext_material_sdf_rrect },
		{ "soluna.netjs", luaopen_soluna_netjs },
		{ NULL, NULL },
	};
	luaL_newlib(L, modules);
	return 1;
}

#endif
