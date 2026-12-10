/* soluna_netjs.c —— Web 端网络桥的 Lua 绑定（emscripten）。
 *
 * 依赖 clibs/netjs/soluna_ws.js、clibs/netjs/soluna_http.js 提供的 C 符号（--js-library），
 * 把浏览器 WebSocket / fetch 暴露成 Lua 模块 "soluna.netjs"：
 *
 *   soluna.netjs.ws_new(url) -> id | nil, err
 *   soluna.netjs.ws_state(id) -> "connecting" | "open" | "closed" | "error"
 *   soluna.netjs.ws_error(id) -> string | nil
 *   soluna.netjs.ws_send(id, text) -> boolean
 *   soluna.netjs.ws_poll(id) -> string | nil
 *   soluna.netjs.ws_close(id)
 *
 *   soluna.netjs.http_new(method, url, headers_json, body) -> id | nil, err
 *   soluna.netjs.http_state(id) -> "pending" | "ok" | "error"
 *   soluna.netjs.http_status(id) -> number
 *   soluna.netjs.http_headers(id) -> headers_json | nil
 *   soluna.netjs.http_body(id) -> string | nil
 *   soluna.netjs.http_error(id) -> string | nil
 *   soluna.netjs.http_cancel(id)
 *   soluna.netjs.http_free(id)
 *
 * 编译进 wasm 主模块，或按 extlua 外部模块编译（定义 SOLUNA_NETJS_EXTLUA，
 * 与 lsocket_extlua.c 同样并入 soluna/extlua/extlua.c）。
 */
#include <lua.h>
#include <lauxlib.h>
#include <stdlib.h>

#if defined(__EMSCRIPTEN__)

extern int soluna_ws_create(const char *url);
extern int soluna_ws_state(int id);
extern const char *soluna_ws_error(int id);
extern int soluna_ws_send(int id, const char *text);
extern const char *soluna_ws_poll(int id);
extern void soluna_ws_close(int id);

extern int soluna_http_create(const char *method, const char *url,
                           const char *headers_json, const char *body);
extern int soluna_http_state(int id);
extern int soluna_http_status(int id);
extern const char *soluna_http_headers(int id);
extern const char *soluna_http_body(int id);
extern const char *soluna_http_error(int id);
extern void soluna_http_cancel(int id);
extern void soluna_http_free(int id);

#else

static int soluna_ws_create(const char *url) { (void)url; return 0; }
static int soluna_ws_state(int id) { (void)id; return 2; }
static const char *soluna_ws_error(int id) { (void)id; return NULL; }
static int soluna_ws_send(int id, const char *text) { (void)id; (void)text; return 0; }
static const char *soluna_ws_poll(int id) { (void)id; return NULL; }
static void soluna_ws_close(int id) { (void)id; }
static int soluna_http_create(const char *method, const char *url,
                           const char *headers_json, const char *body) {
    (void)method; (void)url; (void)headers_json; (void)body;
    return 0;
}
static int soluna_http_state(int id) { (void)id; return 2; }
static int soluna_http_status(int id) { (void)id; return 0; }
static const char *soluna_http_headers(int id) { (void)id; return NULL; }
static const char *soluna_http_body(int id) { (void)id; return NULL; }
static const char *soluna_http_error(int id) { (void)id; return NULL; }
static void soluna_http_cancel(int id) { (void)id; }
static void soluna_http_free(int id) { (void)id; }

#endif

static const char *WS_STATES[] = { "connecting", "open", "closed", "error" };
static const char *HTTP_STATES[] = { "pending", "ok", "error" };

static int push_owned(lua_State *L, const char *s) {
    if (!s) {
        lua_pushnil(L);
        return 1;
    }
    lua_pushstring(L, s);
    free((void *)s);
    return 1;
}

static int l_ws_new(lua_State *L) {
    const char *url = luaL_checkstring(L, 1);
    int id = soluna_ws_create(url);
    if (id <= 0) {
        lua_pushnil(L);
        lua_pushliteral(L, "websocket bridge unavailable");
        return 2;
    }
    lua_pushinteger(L, id);
    return 1;
}

static int l_ws_state(lua_State *L) {
    int id = (int)luaL_checkinteger(L, 1);
    int st = soluna_ws_state(id);
    if (st < 0 || st > 3) {
        st = 3;
    }
    lua_pushstring(L, WS_STATES[st]);
    return 1;
}

static int l_ws_error(lua_State *L) {
    return push_owned(L, soluna_ws_error((int)luaL_checkinteger(L, 1)));
}

static int l_ws_send(lua_State *L) {
    int id = (int)luaL_checkinteger(L, 1);
    const char *text = luaL_checkstring(L, 2);
    lua_pushboolean(L, soluna_ws_send(id, text));
    return 1;
}

static int l_ws_poll(lua_State *L) {
    return push_owned(L, soluna_ws_poll((int)luaL_checkinteger(L, 1)));
}

static int l_ws_close(lua_State *L) {
    soluna_ws_close((int)luaL_checkinteger(L, 1));
    return 0;
}

static int l_http_new(lua_State *L) {
    const char *method = luaL_checkstring(L, 1);
    const char *url = luaL_checkstring(L, 2);
    const char *headers = lua_isnoneornil(L, 3) ? "{}" : luaL_checkstring(L, 3);
    const char *body = lua_isnoneornil(L, 4) ? NULL : luaL_checkstring(L, 4);
    int id = soluna_http_create(method, url, headers, body);
    if (id <= 0) {
        lua_pushnil(L);
        lua_pushliteral(L, "fetch bridge unavailable");
        return 2;
    }
    lua_pushinteger(L, id);
    return 1;
}

static int l_http_state(lua_State *L) {
    int id = (int)luaL_checkinteger(L, 1);
    int st = soluna_http_state(id);
    if (st < 0 || st > 2) {
        st = 2;
    }
    lua_pushstring(L, HTTP_STATES[st]);
    return 1;
}

static int l_http_status(lua_State *L) {
    lua_pushinteger(L, soluna_http_status((int)luaL_checkinteger(L, 1)));
    return 1;
}

static int l_http_headers(lua_State *L) {
    return push_owned(L, soluna_http_headers((int)luaL_checkinteger(L, 1)));
}

static int l_http_body(lua_State *L) {
    return push_owned(L, soluna_http_body((int)luaL_checkinteger(L, 1)));
}

static int l_http_error(lua_State *L) {
    return push_owned(L, soluna_http_error((int)luaL_checkinteger(L, 1)));
}

static int l_http_cancel(lua_State *L) {
    soluna_http_cancel((int)luaL_checkinteger(L, 1));
    return 0;
}

static int l_http_free(lua_State *L) {
    soluna_http_free((int)luaL_checkinteger(L, 1));
    return 0;
}

static luaL_Reg netjs_funcs[] = {
    { "ws_new", l_ws_new },
    { "ws_state", l_ws_state },
    { "ws_error", l_ws_error },
    { "ws_send", l_ws_send },
    { "ws_poll", l_ws_poll },
    { "ws_close", l_ws_close },
    { "http_new", l_http_new },
    { "http_state", l_http_state },
    { "http_status", l_http_status },
    { "http_headers", l_http_headers },
    { "http_body", l_http_body },
    { "http_error", l_http_error },
    { "http_cancel", l_http_cancel },
    { "http_free", l_http_free },
    { NULL, NULL },
};

int luaopen_soluna_netjs(lua_State *L) {
    luaL_newlib(L, netjs_funcs);
    return 1;
}

#if defined(SOLUNA_NETJS_EXTLUA)
LUA_API void luaapi_init(lua_State *L);

#if defined(_WIN32)
#define EXTLUA_EXPORT __declspec(dllexport)
#else
#define EXTLUA_EXPORT __attribute__((visibility("default")))
#endif

EXTLUA_EXPORT int
extlua_init(lua_State *L) {
    luaapi_init(L);
    luaL_Reg modules[] = {
        { "soluna.netjs", luaopen_soluna_netjs },
        { NULL, NULL },
    };
    luaL_newlib(L, modules);
    return 1;
}
#endif
