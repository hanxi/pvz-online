/* tls.c —— 非阻塞 TLS 传输（mbedTLS），复用 lsocket 的 TCP 连接。
 *
 * 设计：不碰 HTTP/WS 协议层，只提供与 socket.lua 相同的字节流接口：
 *   status / recv / try_send / close / error / error_kind
 *
 * TLS 握手在 status() 里推进；上层本来就每帧调用 status()。
 * mbedTLS 的 BIO 回调通过 Lua C API 调用 raw lsocket 的 status/recv/send/close，
 * 因此不重复实现 DNS、非阻塞 connect 和 select。
 *
 * 证书：默认强校验；CA 查找顺序 opts.ca_file -> PVZ_TLS_CA ->
 * assets/tls/cacert.pem -> 系统路径。insecure 仅在 PVZ_TLS_INSECURE=1 时生效。
 */
#include <lua.h>
#include <lauxlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <stdint.h>
#include <limits.h>

#if defined(_WIN32)
#include <io.h>
#define access _access
#define R_OK 4
#else
#include <unistd.h>
#endif

#include "mbedtls/ssl.h"
#include "mbedtls/entropy.h"
#include "mbedtls/ctr_drbg.h"
#include "mbedtls/x509_crt.h"
#include "mbedtls/error.h"
#include "mbedtls/net_sockets.h"
#if defined(MBEDTLS_PSA_CRYPTO_C)
#include "psa/crypto.h"
#endif

#define TLS_SOCK_MT "soluna.tls.sock"

typedef struct Tls {
    mbedtls_ssl_context ssl;
    mbedtls_ssl_config conf;
    mbedtls_x509_crt ca;
    mbedtls_entropy_context entropy;
    mbedtls_ctr_drbg_context ctr_drbg;
    lua_State *L;
    int raw_ref;
    int state; /* 0 connecting / 1 open / 2 closed / 3 error */
    int raw_closed;
    int io_error;
    char err[320];
    char err_kind[24];
    unsigned char *in;
    size_t in_len;
    size_t in_cap;
    unsigned char *out;
    size_t out_len;
    size_t out_cap;
    int out_pending;
} Tls;

static const char *STATE_NAMES[] = { "connecting", "open", "closed", "error" };

static void set_error(Tls *t, const char *kind, const char *fmt, ...) {
    snprintf(t->err_kind, sizeof(t->err_kind), "%s", kind ? kind : "tls");
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(t->err, sizeof(t->err), fmt, ap);
    va_end(ap);
}

static Tls *check_tls(lua_State *L) {
    return (Tls *)luaL_checkudata(L, 1, TLS_SOCK_MT);
}

/* pcall 的错误对象不一定是字符串，直接塞给 %s 会是 UB */
static const char *errstr(lua_State *L) {
    const char *s = lua_tostring(L, -1);
    return s ? s : "?";
}

static int reserve(unsigned char **buf, size_t *cap, size_t need) {
    if (need <= *cap) {
        return 1;
    }
    size_t next = *cap ? *cap : 4096;
    while (next < need) {
        next *= 2;
    }
    unsigned char *p = (unsigned char *)realloc(*buf, next);
    if (!p) {
        return 0;
    }
    *buf = p;
    *cap = next;
    return 1;
}

/* ---- raw lsocket 调用 ---- */

static void raw_close(Tls *t) {
    if (t->raw_closed || t->raw_ref == LUA_NOREF || t->L == NULL) {
        t->raw_closed = 1;
        return;
    }
    lua_State *L = t->L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, t->raw_ref);
    if (lua_istable(L, -1) || lua_isuserdata(L, -1)) {
        lua_getfield(L, -1, "close");
        lua_pushvalue(L, -2);
        if (lua_pcall(L, 1, 0, 0) != LUA_OK) {
            lua_pop(L, 1);
        }
    }
    lua_settop(L, top);
    t->raw_closed = 1;
}

static int raw_status(Tls *t, char *out, size_t outlen) {
    lua_State *L = t->L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, t->raw_ref);
    lua_getfield(L, -1, "status");
    lua_pushvalue(L, -2);
    if (lua_pcall(L, 1, 1, 0) != LUA_OK) {
        set_error(t, "network", "raw status: %s", errstr(L));
        snprintf(out, outlen, "error");
        lua_settop(L, top);
        return 0;
    }
    const char *s = lua_tostring(L, -1);
    snprintf(out, outlen, "%s", s ? s : "error");
    lua_settop(L, top);
    return 1;
}

/* 返回：1 有数据 / 0 again / -1 closed / -2 error */
static int raw_recv(Tls *t, size_t max) {
    lua_State *L = t->L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, t->raw_ref);
    lua_getfield(L, -1, "recv");
    lua_pushvalue(L, -2);
    lua_pushinteger(L, (lua_Integer)max);
    if (lua_pcall(L, 2, 2, 0) != LUA_OK) {
        set_error(t, "network", "raw recv error: %s", errstr(L));
        lua_settop(L, top);
        return -2;
    }
    int rc = -2;
    if (lua_type(L, -2) == LUA_TSTRING) {
        size_t n = 0;
        const char *p = lua_tolstring(L, -2, &n);
        if (reserve(&t->in, &t->in_cap, n) && n > 0) {
            memcpy(t->in, p, n);
            t->in_len = n;
            rc = 1;
        } else if (n == 0) {
            rc = 0;
        } else {
            set_error(t, "network", "in buffer allocation failed");
            rc = -2;
        }
    } else {
        const char *err = lua_tostring(L, -1);
        if (err && strcmp(err, "again") == 0) {
            rc = 0;
        } else if (err && strcmp(err, "closed") == 0) {
            rc = -1;
        } else {
            set_error(t, "network", "raw recv: %s", err ? err : "error");
            rc = -2;
        }
    }
    lua_settop(L, top);
    return rc;
}

/* 返回：1 写了 n 字节 / 0 again / -1 closed / -2 error */
static int raw_send(Tls *t, const unsigned char *data, size_t len, size_t *sent) {
    lua_State *L = t->L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, t->raw_ref);
    lua_getfield(L, -1, "try_send");
    lua_pushvalue(L, -2);
    lua_pushlstring(L, (const char *)data, len);
    if (lua_pcall(L, 2, 2, 0) != LUA_OK) {
        set_error(t, "network", "raw send error: %s", errstr(L));
        lua_settop(L, top);
        return -2;
    }
    int rc;
    *sent = 0;
    if (lua_type(L, -2) == LUA_TNUMBER) {
        *sent = (size_t)lua_tointeger(L, -2);
        rc = 1;
    } else {
        const char *err = lua_tostring(L, -1);
        if (err && strcmp(err, "again") == 0) {
            rc = 0;
        } else if (err && strcmp(err, "closed") == 0) {
            rc = -1;
        } else {
            set_error(t, "network", "raw send: %s", err ? err : "closed");
            rc = -2;
        }
    }
    lua_settop(L, top);
    return rc;
}

/* ---- mbedTLS BIO ---- */

/* 0 = 还需要重试，1 = 已写完，-1 = 错误 */
static int flush_out(Tls *t) {
    while (t->out_len > 0) {
        size_t n = 0;
        int rc = raw_send(t, t->out, t->out_len, &n);
        if (rc < 0) {
            t->io_error = 1;
            return -1;
        }
        if (rc == 0) {
            return 0;
        }
        if (n == 0) {
            return 0;
        }
        if (n > t->out_len) {
            n = t->out_len;
        }
        memmove(t->out, t->out + n, t->out_len - n);
        t->out_len -= n;
    }
    return 1;
}

static int bio_send(void *ctx, const unsigned char *buf, size_t len) {
    Tls *t = (Tls *)ctx;
    if (t->io_error) {
        return MBEDTLS_ERR_NET_SEND_FAILED;
    }
    if (!t->out_pending) {
        if (len == 0) {
            return 0;
        }
        if (!reserve(&t->out, &t->out_cap, len)) {
            set_error(t, "network", "out buffer allocation failed");
            t->io_error = 1;
            return MBEDTLS_ERR_NET_SEND_FAILED;
        }
        memcpy(t->out, buf, len);
        t->out_len = len;
        t->out_pending = 1;
    }
    int rc = flush_out(t);
    if (rc < 0) {
        return MBEDTLS_ERR_NET_SEND_FAILED;
    }
    if (rc == 0) {
        return MBEDTLS_ERR_SSL_WANT_WRITE;
    }
    t->out_pending = 0;
    return (int)len;
}

static int bio_recv(void *ctx, unsigned char *buf, size_t len) {
    Tls *t = (Tls *)ctx;
    if (t->io_error) {
        return MBEDTLS_ERR_NET_RECV_FAILED;
    }
    if (len == 0) {
        return 0;
    }
    if (t->in_len == 0) {
        int rc = raw_recv(t, len ? len : 4096);
        if (rc == 0) {
            return MBEDTLS_ERR_SSL_WANT_READ;
        }
        if (rc == -1) {
            return 0; /* EOF：交给 mbedTLS 映射 close_notify / 截断 */
        }
        if (rc < 0) {
            return MBEDTLS_ERR_NET_RECV_FAILED;
        }
    }
    if (t->in_len == 0) {
        return MBEDTLS_ERR_SSL_WANT_READ;
    }
    size_t n = len < t->in_len ? len : t->in_len;
    memcpy(buf, t->in, n);
    memmove(t->in, t->in + n, t->in_len - n);
    t->in_len -= n;
    return (int)n;
}

/* ---- 状态机 ---- */

static void fail_handshake(Tls *t, int ret) {
    int verify_failed = ret == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED;
    uint32_t flags = verify_failed ? mbedtls_ssl_get_verify_result(&t->ssl) : 0;
    if (verify_failed || flags != 0) {
        char info[512];
        if (flags != 0) {
            mbedtls_x509_crt_verify_info(info, sizeof(info), "", flags);
        } else {
            snprintf(info, sizeof(info), "certificate verification failed");
        }
        set_error(t, "tls_verify", "certificate verify failed: %s", info);
    } else {
        char ebuf[256];
        mbedtls_strerror(ret, ebuf, sizeof(ebuf));
        set_error(t, "tls_protocol", "handshake failed: %s (0x%x)", ebuf, (unsigned)-ret);
    }
    t->state = 3;
    raw_close(t);
}

/* 返回 1 open / 0 connecting / 3 error */
static int tls_update(Tls *t) {
    if (t->state == 1 || t->state == 2 || t->state == 3) {
        return t->state;
    }
    char st[32];
    raw_status(t, st, sizeof(st));
    if (strcmp(st, "connecting") == 0) {
        return 0;
    }
    if (strcmp(st, "error") == 0 || strcmp(st, "closed") == 0) {
        if (!t->err[0]) {
            set_error(t, "network", "tcp %s before tls handshake", st);
        }
        t->state = 3;
        raw_close(t);
        return 3;
    }
    if (!t->raw_closed && t->state == 0) {
        int ret = mbedtls_ssl_handshake(&t->ssl);
        if (ret == 0) {
            t->state = 1;
            return 1;
        }
        if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) {
            return 0;
        }
        fail_handshake(t, ret);
    }
    return t->state;
}

/* ---- Lua 方法 ---- */

static int l_status(lua_State *L) {
    Tls *t = check_tls(L);
    tls_update(t);
    lua_pushstring(L, STATE_NAMES[t->state]);
    return 1;
}

static int l_recv(lua_State *L) {
    Tls *t = check_tls(L);
    int max = (int)luaL_optinteger(L, 2, 16384);
    if (max <= 0) {
        max = 16384;
    }
    if (max > 16384) {
        max = 16384;
    }
    tls_update(t);
    if (t->state != 1) {
        lua_pushnil(L);
        lua_pushstring(L, STATE_NAMES[t->state]);
        return 2;
    }
    unsigned char buf[16384];
    int ret = mbedtls_ssl_read(&t->ssl, buf, (size_t)max);
    if (ret > 0) {
        lua_pushlstring(L, (const char *)buf, (size_t)ret);
        return 1;
    }
    if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE
        || ret == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET) {
        lua_pushnil(L);
        lua_pushliteral(L, "again");
        return 2;
    }
    if (ret == 0 || ret == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) {
        t->state = 2;
        raw_close(t);
        lua_pushnil(L);
        lua_pushliteral(L, "closed");
        return 2;
    }
    {
        char ebuf[256];
        mbedtls_strerror(ret, ebuf, sizeof(ebuf));
        set_error(t, "tls_protocol", "read failed: %s (0x%x)", ebuf, (unsigned)-ret);
        t->state = 3;
        raw_close(t);
    }
    lua_pushnil(L);
    lua_pushliteral(L, "error");
    return 2;
}

static int l_send(lua_State *L) {
    Tls *t = check_tls(L);
    size_t len = 0;
    const char *data = luaL_checklstring(L, 2, &len);
    tls_update(t);
    if (t->state != 1) {
        lua_pushnil(L);
        lua_pushstring(L, STATE_NAMES[t->state]);
        return 2;
    }
    if (len > INT_MAX) {
        lua_pushnil(L);
        lua_pushliteral(L, "too large");
        return 2;
    }
    int ret = mbedtls_ssl_write(&t->ssl, (const unsigned char *)data, len);
    if (ret > 0) {
        lua_pushinteger(L, ret);
        return 1;
    }
    if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE
        || ret == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET) {
        lua_pushnil(L);
        lua_pushliteral(L, "again");
        return 2;
    }
    {
        char ebuf[256];
        mbedtls_strerror(ret, ebuf, sizeof(ebuf));
        set_error(t, "tls_protocol", "write failed: %s (0x%x)", ebuf, (unsigned)-ret);
        t->state = 3;
        raw_close(t);
    }
    lua_pushnil(L);
    lua_pushliteral(L, "error");
    return 2;
}

static int l_close(lua_State *L) {
    Tls *t = check_tls(L);
    if (t->state == 1) {
        mbedtls_ssl_close_notify(&t->ssl);
    }
    raw_close(t);
    t->state = 2;
    return 0;
}

static int l_error(lua_State *L) {
    Tls *t = check_tls(L);
    if (t->err[0]) {
        lua_pushstring(L, t->err);
    } else {
        lua_pushnil(L);
    }
    return 1;
}

static int l_error_kind(lua_State *L) {
    Tls *t = check_tls(L);
    if (t->err_kind[0]) {
        lua_pushstring(L, t->err_kind);
    } else {
        lua_pushnil(L);
    }
    return 1;
}

static int l_tostring(lua_State *L) {
    Tls *t = check_tls(L);
    lua_pushfstring(L, "soluna.tls.sock(%s)", STATE_NAMES[t->state]);
    return 1;
}

static int l_gc(lua_State *L) {
    Tls *t = (Tls *)luaL_checkudata(L, 1, TLS_SOCK_MT);
    raw_close(t);
    mbedtls_ssl_free(&t->ssl);
    mbedtls_ssl_config_free(&t->conf);
    mbedtls_x509_crt_free(&t->ca);
    mbedtls_ctr_drbg_free(&t->ctr_drbg);
    mbedtls_entropy_free(&t->entropy);
    free(t->in);
    free(t->out);
    t->in = t->out = NULL;
    t->in_len = t->in_cap = t->out_len = t->out_cap = 0;
    if (t->raw_ref != LUA_NOREF && t->L) {
        luaL_unref(t->L, LUA_REGISTRYINDEX, t->raw_ref);
        t->raw_ref = LUA_NOREF;
    }
    return 0;
}

static const char *find_ca(const char *explicit_path) {
    if (explicit_path && explicit_path[0]) {
        return explicit_path;
    }
    const char *env = getenv("PVZ_TLS_CA");
    if (env && env[0]) {
        return env;
    }
    static const char *paths[] = {
        "assets/tls/cacert.pem",
        "../assets/tls/cacert.pem",
#if defined(_WIN32)
        "cacert.pem",
#else
        "/etc/ssl/cert.pem",
        "/etc/ssl/certs/ca-certificates.crt",
        "/usr/local/etc/openssl/cert.pem",
#endif
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        if (access(paths[i], R_OK) == 0) {
            return paths[i];
        }
    }
    return NULL;
}

static int l_wrap(lua_State *L) {
    luaL_checkany(L, 1); /* raw socket userdata */
    const char *host = luaL_checkstring(L, 2);
    const char *server_name = host;
    const char *ca_file = NULL;
    int verify = 1;
    int insecure = 0;
    if (lua_istable(L, 3)) {
        lua_getfield(L, 3, "server_name");
        if (lua_isstring(L, -1)) {
            server_name = lua_tostring(L, -1);
        }
        lua_pop(L, 1);
        lua_getfield(L, 3, "ca_file");
        if (lua_isstring(L, -1)) {
            ca_file = lua_tostring(L, -1);
        }
        lua_pop(L, 1);
        lua_getfield(L, 3, "insecure");
        if (lua_toboolean(L, -1)) {
            insecure = 1;
        }
        lua_pop(L, 1);
    }
    if (insecure) {
        const char *flag = getenv("PVZ_TLS_INSECURE");
        if (!flag || strcmp(flag, "1") != 0) {
            insecure = 0;
        } else {
            fprintf(stderr, "[TLS] certificate verification disabled (PVZ_TLS_INSECURE=1)\n");
            verify = 0;
        }
    }
    if (!server_name || !server_name[0]) {
        return luaL_error(L, "tls: server_name is required");
    }

    Tls *t = (Tls *)lua_newuserdatauv(L, sizeof(Tls), 1);
    memset(t, 0, sizeof(*t));
    t->state = 0;
    t->L = L;
    t->raw_ref = LUA_NOREF;
    lua_pushvalue(L, 1);
    t->raw_ref = luaL_ref(L, LUA_REGISTRYINDEX);
    luaL_getmetatable(L, TLS_SOCK_MT);
    lua_setmetatable(L, -2);

    mbedtls_ssl_init(&t->ssl);
    mbedtls_ssl_config_init(&t->conf);
    mbedtls_x509_crt_init(&t->ca);
    mbedtls_entropy_init(&t->entropy);
    mbedtls_ctr_drbg_init(&t->ctr_drbg);

#if defined(MBEDTLS_PSA_CRYPTO_C)
    psa_crypto_init();
#endif

    static const char *pers = "soluna-tls";
    int ret = mbedtls_ctr_drbg_seed(&t->ctr_drbg, mbedtls_entropy_func,
                                    &t->entropy, (const unsigned char *)pers,
                                    strlen(pers));
    if (ret != 0) {
        return luaL_error(L, "tls: rng seed failed (%d)", ret);
    }
    ret = mbedtls_ssl_config_defaults(&t->conf, MBEDTLS_SSL_IS_CLIENT,
                                      MBEDTLS_SSL_TRANSPORT_STREAM,
                                      MBEDTLS_SSL_PRESET_DEFAULT);
    if (ret != 0) {
        return luaL_error(L, "tls: config failed (%d)", ret);
    }
    mbedtls_ssl_conf_rng(&t->conf, mbedtls_ctr_drbg_random, &t->ctr_drbg);
    mbedtls_ssl_conf_min_tls_version(&t->conf, MBEDTLS_SSL_VERSION_TLS1_2);
    mbedtls_ssl_conf_authmode(&t->conf, verify ? MBEDTLS_SSL_VERIFY_REQUIRED
                                               : MBEDTLS_SSL_VERIFY_NONE);
    static const char *alpn[] = { "http/1.1", NULL };
    mbedtls_ssl_conf_alpn_protocols(&t->conf, alpn);

    if (verify) {
        const char *ca = find_ca(ca_file);
        if (!ca) {
            return luaL_error(L, "tls: no CA bundle (set PVZ_TLS_CA or assets/tls/cacert.pem)");
        }
        ret = mbedtls_x509_crt_parse_file(&t->ca, ca);
        if (ret < 0) {
            return luaL_error(L, "tls: parse CA failed (%d): %s", ret, ca);
        }
        mbedtls_ssl_conf_ca_chain(&t->conf, &t->ca, NULL);
    }

    ret = mbedtls_ssl_setup(&t->ssl, &t->conf);
    if (ret != 0) {
        return luaL_error(L, "tls: ssl setup failed (%d)", ret);
    }
    ret = mbedtls_ssl_set_hostname(&t->ssl, server_name);
    if (ret != 0) {
        return luaL_error(L, "tls: set hostname failed (%d)", ret);
    }
    mbedtls_ssl_set_bio(&t->ssl, t, bio_send, bio_recv, NULL);

    return 1;
}

int luaopen_tls(lua_State *L) {
    luaL_newmetatable(L, TLS_SOCK_MT);
    lua_pushcfunction(L, l_gc);
    lua_setfield(L, -2, "__gc");
    /* Lua 5.4+ to-be-closed：local sock <close> = tls.wrap(...) 可确定性释放 */
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "__close");
    lua_pushcfunction(L, l_tostring);
    lua_setfield(L, -2, "__tostring");
    lua_newtable(L);
    lua_pushcfunction(L, l_status);
    lua_setfield(L, -2, "status");
    lua_pushcfunction(L, l_recv);
    lua_setfield(L, -2, "recv");
    lua_pushcfunction(L, l_send);
    lua_setfield(L, -2, "try_send");
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "close");
    lua_pushcfunction(L, l_error);
    lua_setfield(L, -2, "error");
    lua_pushcfunction(L, l_error_kind);
    lua_setfield(L, -2, "error_kind");
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    lua_newtable(L);
    lua_pushcfunction(L, l_wrap);
    lua_setfield(L, -2, "wrap");
    lua_pushboolean(L, 1);
    lua_setfield(L, -2, "available");
    lua_pushliteral(L, "mbedtls");
    lua_setfield(L, -2, "backend");
    return 1;
}
