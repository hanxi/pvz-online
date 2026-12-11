/* soluna_netjs.c —— Web 端网络桥的 Lua 绑定（emscripten extlua side module）。
 *
 * 浏览器 WebSocket / fetch 的实现在本文件的 EM_JS 里，不依赖 --js-library：
 * side module 随 extlua 一起加载，主模块不需要额外接线，也不需要导出符号。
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
 * 线程模型（与 geometry-wars-online 的 clibs/websocket 一致）：
 * 浏览器回调必须跑在持有浏览器事件循环的主线程，Lua 服务跑在 pthread worker。
 * 两个 realm 的 JS 对象互不共享，所以：
 *   - worker 侧用 proxyToMainThread 把建连/发送/关闭投到主线程执行；
 *   - 主线程回调只把数据 memcpy 进 wasm 共享内存里的 C 队列，再用 atomic_flag
 *     通知 Lua 线程；Lua 侧 poll 时加同一把锁取走。
 * 这样消息不经过任何"每线程一份"的 JS 数组。
 */
#include <lua.h>
#include <lauxlib.h>

#if defined(__EMSCRIPTEN__)

#include <emscripten.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WS_SLOTS 16
#define WS_QUEUE 64
#define WS_MESSAGE_MAX (1024 * 1024)
#define HTTP_SLOTS 16
#define HTTP_BODY_MAX (8 * 1024 * 1024)
#define HTTP_HEADERS_MAX (64 * 1024)
#define HTTP_ERROR_MAX 256
#define NET_ERROR_MAX 256

struct net_message {
	char *data;
	int size;
};

struct ws_slot {
	int used;
	unsigned gen;
	int state; /* 0 connecting, 1 open, 2 closed, 3 error */
	char error[NET_ERROR_MAX];
	struct net_message queue[WS_QUEUE];
	unsigned head, count;
	atomic_flag lock;
};

struct http_slot {
	int used;
	unsigned gen;
	int state; /* 0 pending, 1 ok, 2 error */
	int status;
	char *headers;
	int headers_size;
	char *body;
	int body_size;
	char *error;
	int error_size;
	atomic_flag lock;
};

static struct ws_slot ws_slots[WS_SLOTS];
static struct http_slot http_slots[HTTP_SLOTS];

static void
lock_flag(atomic_flag *f) {
	while (atomic_flag_test_and_set_explicit(f, memory_order_acquire)) {
		/* 临界区只有 memcpy 和状态位，不在这里调用 Lua 分配。 */
	}
}

static void
unlock_flag(atomic_flag *f) {
	atomic_flag_clear_explicit(f, memory_order_release);
}

/* id 高 24 位是代次、低 8 位是槽位：close/free 后代次自增，迟到的浏览器回调
 * 会被丢弃并释放自己带来的缓冲，不会写进复用后的槽位。 */
static int
make_id(int slot, unsigned gen) {
	return (int)(((gen & 0x7fffff) << 8) | (unsigned)slot);
}

static int
id_slot(int id) {
	return id & 0xff;
}

static unsigned
id_gen(int id) {
	return (unsigned)id >> 8;
}

static void
ws_queue_clear(struct ws_slot *s) {
	for (unsigned i = 0; i < s->count; i++) {
		unsigned index = (s->head + i) % WS_QUEUE;
		free(s->queue[index].data);
		s->queue[index].data = NULL;
		s->queue[index].size = 0;
	}
	s->head = 0;
	s->count = 0;
}

static void
http_clear(struct http_slot *s) {
	free(s->headers);
	free(s->body);
	free(s->error);
	s->headers = NULL;
	s->body = NULL;
	s->error = NULL;
	s->headers_size = s->body_size = s->error_size = 0;
}

/* 主线程回调：event 1=open 2=closed 3=message 4=error。 */
static void
ws_event(int id, int event, const void *data, int size) {
	int slot = id_slot(id);
	if (slot < 0 || slot >= WS_SLOTS) {
		return;
	}
	struct ws_slot *s = &ws_slots[slot];
	lock_flag(&s->lock);
	if (!s->used || s->gen != id_gen(id)) {
		unlock_flag(&s->lock);
		return;
	}
	switch (event) {
	case 1:
		if (s->state == 0) {
			s->state = 1;
		}
		break;
	case 2:
		s->state = 2;
		if (s->error[0] == 0) {
			snprintf(s->error, sizeof(s->error), "WebSocket connection closed");
		}
		break;
	case 3:
		if (s->state == 1 && size >= 0 && size <= WS_MESSAGE_MAX) {
			if (s->count == WS_QUEUE) {
				/* 队列满意味着上层已经卡住，按断线处理而不是静默丢协议消息。 */
				s->state = 2;
				snprintf(s->error, sizeof(s->error), "WebSocket receive queue overflow");
				break;
			}
			char *copy = (char *)malloc(size > 0 ? (size_t)size : 1);
			if (copy == NULL) {
				s->state = 3;
				snprintf(s->error, sizeof(s->error), "WebSocket allocation failed");
				break;
			}
			if (size > 0) {
				memcpy(copy, data, (size_t)size);
			}
			unsigned index = (s->head + s->count) % WS_QUEUE;
			s->queue[index].data = copy;
			s->queue[index].size = size;
			s->count++;
		}
		break;
	case 4:
		s->state = 3;
		snprintf(s->error, sizeof(s->error), "WebSocket connection failed");
		break;
	}
	unlock_flag(&s->lock);
}

/* 主线程回调：state 1=ok 2=error；缓冲由主线程 malloc，http_free 负责释放。 */
static void
http_event(int id, int state, int status, char *headers, int headers_size, char *body,
		int body_size, char *error, int error_size) {
	int slot = id_slot(id);
	if (slot < 0 || slot >= HTTP_SLOTS) {
		free(headers);
		free(body);
		free(error);
		return;
	}
	struct http_slot *s = &http_slots[slot];
	lock_flag(&s->lock);
	if (!s->used || s->gen != id_gen(id)) {
		unlock_flag(&s->lock);
		free(headers);
		free(body);
		free(error);
		return;
	}
	http_clear(s);
	s->state = state == 1 ? 1 : 2;
	s->status = status;
	s->headers = headers;
	s->headers_size = headers_size;
	s->body = body;
	s->body_size = body_size;
	s->error = error;
	s->error_size = error_size;
	unlock_flag(&s->lock);
}

/* op 0=connect 1=send 2=close；cb 是 ws_event 的 wasm 表索引。 */
EM_JS(int, netjs_ws_main, (const char *code, int op, int id, const char *url, const void *data, int size, uintptr_t cb), {
	if (ENVIRONMENT_IS_PTHREAD) {
		return proxyToMainThread(0, code, true, op, id, url, data, size, cb);
	}
	return ASM_CONSTS[code](op, id, url, data, size, cb);
});

/* op 0=start 1=cancel；headers 是 JSON 字符串，body 为 NULL 表示无请求体。 */
EM_JS(int, netjs_http_main, (const char *code, int op, int id, const char *method, const char *url, const char *headers, const void *body, int size, uintptr_t cb), {
	if (ENVIRONMENT_IS_PTHREAD) {
		return proxyToMainThread(0, code, true, op, id, method, url, headers, body, size, cb);
	}
	return ASM_CONSTS[code](op, id, method, url, headers, body, size, cb);
});

#define WS_CODE(...) CODE_EXPR(#__VA_ARGS__)
#define HTTP_CODE(...) CODE_EXPR(#__VA_ARGS__)

static int
ws_call(int op, int id, const char *url, const void *data, int size, uintptr_t cb) {
	return netjs_ws_main(WS_CODE({
		const sockets = Module['pvzNetjsSockets'] ||= new Map();
		try {
			if ($0 === 0) {
				const callback = getWasmTableEntry($5);
				const notify = (event, pointer = 0, length = 0) => callback($1, event, pointer, length);
				const socket = new WebSocket(UTF8ToString($2));
				socket.binaryType = 'arraybuffer';
				socket.onopen = () => notify(1);
				socket.onclose = () => notify(2);
				socket.onerror = () => notify(4);
				socket.onmessage = (event) => {
					const bytes = typeof event.data === 'string'
						? new TextEncoder().encode(event.data) : new Uint8Array(event.data);
					if (bytes.length > 1048576) {
						notify(4);
						return;
					}
					const pointer = _malloc(bytes.length || 1);
					if (!pointer) {
						notify(4);
						return;
					}
					try {
						HEAPU8.set(bytes, pointer);
						notify(3, pointer, bytes.length);
					} finally {
						_free(pointer);
					}
				};
				sockets.set($1, socket);
				return 1;
			}
			const socket = sockets.get($1);
			if (!socket) {
				return 0;
			}
			if ($0 === 1) {
				if (socket.readyState !== WebSocket.OPEN || socket.bufferedAmount >= 1048576) {
					return 0;
				}
				socket.send(HEAPU8.slice($3, $3 + $4));
				return 1;
			}
			socket.onopen = socket.onmessage = socket.onerror = socket.onclose = null;
			sockets.delete($1);
			socket.close(1000);
			return 1;
		} catch (error) {
			return 0;
		}
	}), op, id, url, data, size, cb);
}

static int
http_call(int op, int id, const char *method, const char *url, const char *headers,
		const void *body, int size, uintptr_t cb) {
	return netjs_http_main(HTTP_CODE({
		const requests = Module['pvzNetjsRequests'] ||= new Map();
		if ($0 === 0) {
			const callback = getWasmTableEntry($8);
			const controller = new AbortController();
			const init = { method: UTF8ToString($2), signal: controller.signal, headers: {} };
			try {
				const parsed = JSON.parse(UTF8ToString($4) || '{}');
				for (const key of Object.keys(parsed)) {
					init.headers[key] = parsed[key];
				}
			} catch (error) {
				/* 非法 JSON 由 Lua 侧保证不会出现；这里按无附加头处理。 */
			}
			if ($7 > 0) {
				init.body = HEAPU8.slice($6, $6 + $7);
			}
			requests.set($1, controller);
			fetch(UTF8ToString($3), init).then(async (response) => {
				const bytes = new Uint8Array(await response.arrayBuffer());
				if (bytes.length > 8388608) {
					throw new Error('response body too large');
				}
				const plain = {};
				response.headers.forEach((value, key) => { plain[key.toLowerCase()] = value; });
				const headerText = JSON.stringify(plain);
				const headerPointer = _malloc(headerText.length + 1);
				const bodyPointer = _malloc(bytes.length || 1);
				if (!headerPointer || !bodyPointer) {
					if (headerPointer) _free(headerPointer);
					if (bodyPointer) _free(bodyPointer);
					throw new Error('response allocation failed');
				}
				stringToUTF8(headerText, headerPointer, headerText.length + 1);
				HEAPU8.set(bytes, bodyPointer);
				callback($1, 1, response.status, headerPointer, headerText.length, bodyPointer, bytes.length, 0, 0);
			}).catch((error) => {
				const message = String(error && error.message ? error.message : error || 'network error');
				const pointer = _malloc(message.length + 1);
				if (pointer) {
					stringToUTF8(message, pointer, message.length + 1);
					callback($1, 2, 0, 0, 0, 0, 0, pointer, message.length);
				} else {
					callback($1, 2, 0, 0, 0, 0, 0, 0, 0);
				}
			}).finally(() => {
				requests.delete($1);
			});
			return 1;
		}
		const controller = requests.get($1);
		if (controller) {
			controller.abort();
			requests.delete($1);
		}
		return 1;
	}), op, id, method, url, headers, body, size, cb);
}

static const char *WS_STATES[] = { "connecting", "open", "closed", "error" };
static const char *HTTP_STATES[] = { "pending", "ok", "error" };

static int
l_ws_new(lua_State *L) {
	const char *url = luaL_checkstring(L, 1);
	for (int i = 0; i < WS_SLOTS; i++) {
		struct ws_slot *s = &ws_slots[i];
		lock_flag(&s->lock);
		if (s->used) {
			unlock_flag(&s->lock);
			continue;
		}
		unsigned gen = (s->gen + 1) & 0x7fffff;
		s->gen = gen;
		s->used = 1;
		s->state = 0;
		s->error[0] = 0;
		s->head = 0;
		s->count = 0;
		unlock_flag(&s->lock);
		int id = make_id(i, gen);
		if (!ws_call(0, id, url, NULL, 0, (uintptr_t)ws_event)) {
			lock_flag(&s->lock);
			s->used = 0;
			s->gen = (gen + 1) & 0x7fffff;
			s->error[0] = 0;
			unlock_flag(&s->lock);
			lua_pushnil(L);
			lua_pushliteral(L, "WebSocket connect failed");
			return 2;
		}
		lua_pushinteger(L, id);
		return 1;
	}
	lua_pushnil(L);
	lua_pushliteral(L, "too many WebSocket connections");
	return 2;
}

static int
l_ws_state(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	if (slot < 0 || slot >= WS_SLOTS) {
		lua_pushliteral(L, "error");
		return 1;
	}
	struct ws_slot *s = &ws_slots[slot];
	lock_flag(&s->lock);
	int state = (!s->used || s->gen != id_gen(id)) ? 3 : s->state;
	unlock_flag(&s->lock);
	if (state < 0 || state > 3) {
		state = 3;
	}
	lua_pushstring(L, WS_STATES[state]);
	return 1;
}

static int
l_ws_error(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	char error[NET_ERROR_MAX];
	error[0] = 0;
	if (slot >= 0 && slot < WS_SLOTS) {
		struct ws_slot *s = &ws_slots[slot];
		lock_flag(&s->lock);
		if (s->used && s->gen == id_gen(id)) {
			memcpy(error, s->error, sizeof(error));
			error[sizeof(error) - 1] = 0;
		}
		unlock_flag(&s->lock);
	}
	if (error[0] == 0) {
		lua_pushnil(L);
	} else {
		lua_pushstring(L, error);
	}
	return 1;
}

static int
l_ws_send(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	size_t size;
	const char *text = luaL_checklstring(L, 2, &size);
	luaL_argcheck(L, size <= WS_MESSAGE_MAX, 2, "message too large");
	int slot = id_slot(id);
	if (slot < 0 || slot >= WS_SLOTS) {
		lua_pushboolean(L, 0);
		return 1;
	}
	struct ws_slot *s = &ws_slots[slot];
	lock_flag(&s->lock);
	int open = s->used && s->gen == id_gen(id) && s->state == 1;
	unlock_flag(&s->lock);
	if (!open) {
		lua_pushboolean(L, 0);
		return 1;
	}
	lua_pushboolean(L, ws_call(1, id, NULL, text, (int)size, 0));
	return 1;
}

static int
l_ws_poll(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	if (slot < 0 || slot >= WS_SLOTS) {
		return 0;
	}
	struct ws_slot *s = &ws_slots[slot];
	struct net_message message = { NULL, 0 };
	lock_flag(&s->lock);
	if (s->used && s->gen == id_gen(id) && s->count > 0) {
		message = s->queue[s->head];
		s->queue[s->head].data = NULL;
		s->queue[s->head].size = 0;
		s->head = (s->head + 1) % WS_QUEUE;
		s->count--;
	}
	unlock_flag(&s->lock);
	if (message.data == NULL) {
		return 0;
	}
	lua_pushlstring(L, message.data, (size_t)message.size);
	free(message.data);
	return 1;
}

static int
l_ws_close(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	if (slot < 0 || slot >= WS_SLOTS) {
		return 0;
	}
	struct ws_slot *s = &ws_slots[slot];
	lock_flag(&s->lock);
	int used = s->used && s->gen == id_gen(id);
	unlock_flag(&s->lock);
	if (!used) {
		return 0;
	}
	/* 同步 detach：返回后主线程不会再回调这个槽位。 */
	ws_call(2, id, NULL, NULL, 0, 0);
	lock_flag(&s->lock);
	ws_queue_clear(s);
	s->used = 0;
	s->gen = (s->gen + 1) & 0x7fffff;
	s->error[0] = 0;
	unlock_flag(&s->lock);
	return 0;
}

static int
l_http_new(lua_State *L) {
	const char *method = luaL_checkstring(L, 1);
	const char *url = luaL_checkstring(L, 2);
	const char *headers = lua_isnoneornil(L, 3) ? "{}" : luaL_checkstring(L, 3);
	const char *body = lua_isnoneornil(L, 4) ? NULL : luaL_checkstring(L, 4);
	size_t body_size = body ? strlen(body) : 0;
	luaL_argcheck(L, body_size <= HTTP_BODY_MAX, 4, "request body too large");
	for (int i = 0; i < HTTP_SLOTS; i++) {
		struct http_slot *s = &http_slots[i];
		lock_flag(&s->lock);
		if (s->used) {
			unlock_flag(&s->lock);
			continue;
		}
		unsigned gen = (s->gen + 1) & 0x7fffff;
		s->gen = gen;
		s->used = 1;
		s->state = 0;
		s->status = 0;
		s->headers = NULL;
		s->body = NULL;
		s->error = NULL;
		s->headers_size = s->body_size = s->error_size = 0;
		unlock_flag(&s->lock);
		int id = make_id(i, gen);
		if (!http_call(0, id, method, url, headers, body, (int)body_size, (uintptr_t)http_event)) {
			lock_flag(&s->lock);
			s->used = 0;
			s->gen = (gen + 1) & 0x7fffff;
			unlock_flag(&s->lock);
			lua_pushnil(L);
			lua_pushliteral(L, "fetch start failed");
			return 2;
		}
		lua_pushinteger(L, id);
		return 1;
	}
	lua_pushnil(L);
	lua_pushliteral(L, "too many HTTP requests");
	return 2;
}

static int
l_http_state(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	int state = 2;
	if (slot >= 0 && slot < HTTP_SLOTS) {
		struct http_slot *s = &http_slots[slot];
		lock_flag(&s->lock);
		if (s->used && s->gen == id_gen(id)) {
			state = s->state;
		}
		unlock_flag(&s->lock);
	}
	if (state < 0 || state > 2) {
		state = 2;
	}
	lua_pushstring(L, HTTP_STATES[state]);
	return 1;
}

static int
l_http_status(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	int status = 0;
	if (slot >= 0 && slot < HTTP_SLOTS) {
		struct http_slot *s = &http_slots[slot];
		lock_flag(&s->lock);
		if (s->used && s->gen == id_gen(id)) {
			status = s->status;
		}
		unlock_flag(&s->lock);
	}
	lua_pushinteger(L, status);
	return 1;
}

/* headers/body/error 只在 http_free 时释放：上层可能先读 body 再读 headers。 */
static int
push_http_field(lua_State *L, int id, int field) {
	int slot = id_slot(id);
	if (slot < 0 || slot >= HTTP_SLOTS) {
		lua_pushnil(L);
		return 1;
	}
	struct http_slot *s = &http_slots[slot];
	char *copy = NULL;
	int size = 0;
	lock_flag(&s->lock);
	if (s->used && s->gen == id_gen(id)) {
		const char *source = NULL;
		switch (field) {
		case 0:
			source = s->headers;
			size = s->headers_size;
			break;
		case 1:
			source = s->body;
			size = s->body_size;
			break;
		default:
			source = s->error;
			size = s->error_size;
			break;
		}
		if (source) {
			copy = (char *)malloc((size_t)size);
			if (copy) {
				memcpy(copy, source, (size_t)size);
			} else {
				size = 0;
			}
		}
	}
	unlock_flag(&s->lock);
	if (copy == NULL) {
		lua_pushnil(L);
		return 1;
	}
	lua_pushlstring(L, copy, (size_t)size);
	free(copy);
	return 1;
}

static int
l_http_headers(lua_State *L) {
	return push_http_field(L, (int)luaL_checkinteger(L, 1), 0);
}

static int
l_http_body(lua_State *L) {
	return push_http_field(L, (int)luaL_checkinteger(L, 1), 1);
}

static int
l_http_error(lua_State *L) {
	return push_http_field(L, (int)luaL_checkinteger(L, 1), 2);
}

static int
l_http_cancel(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	if (slot < 0 || slot >= HTTP_SLOTS) {
		return 0;
	}
	struct http_slot *s = &http_slots[slot];
	lock_flag(&s->lock);
	int used = s->used && s->gen == id_gen(id);
	unlock_flag(&s->lock);
	if (used) {
		http_call(1, id, NULL, NULL, NULL, NULL, 0, 0);
	}
	return 0;
}

static int
l_http_free(lua_State *L) {
	int id = (int)luaL_checkinteger(L, 1);
	int slot = id_slot(id);
	if (slot < 0 || slot >= HTTP_SLOTS) {
		return 0;
	}
	struct http_slot *s = &http_slots[slot];
	lock_flag(&s->lock);
	int used = s->used && s->gen == id_gen(id);
	unlock_flag(&s->lock);
	if (!used) {
		return 0;
	}
	/* abort 是幂等的；即使请求已经完成，主线程也只是删掉 Map 项。 */
	http_call(1, id, NULL, NULL, NULL, NULL, 0, 0);
	char *headers, *body, *error;
	lock_flag(&s->lock);
	headers = s->headers;
	body = s->body;
	error = s->error;
	s->headers = NULL;
	s->body = NULL;
	s->error = NULL;
	s->headers_size = s->body_size = s->error_size = 0;
	s->used = 0;
	s->gen = (s->gen + 1) & 0x7fffff;
	unlock_flag(&s->lock);
	free(headers);
	free(body);
	free(error);
	return 0;
}

static const luaL_Reg netjs_funcs[] = {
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

/* 由 extlua side module 的 extlua_init 注册为 "soluna.netjs"。 */
int
luaopen_soluna_netjs(lua_State *L) {
	luaL_newlib(L, netjs_funcs);
	return 1;
}

#endif
