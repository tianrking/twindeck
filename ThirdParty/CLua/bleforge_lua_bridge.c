#include "bleforge_lua_bridge.h"
#include <string.h>

static void bf_lua_timeout_hook(lua_State *L, lua_Debug *ar) {
    (void)ar;
    luaL_error(L, "Script execution exceeded instruction limit (possible infinite loop)");
}

static const luaL_Reg bf_safe_libs[] = {
    {LUA_GNAME, luaopen_base},
    {LUA_COLIBNAME, luaopen_coroutine},
    {LUA_TABLIBNAME, luaopen_table},
    {LUA_STRLIBNAME, luaopen_string},
    {LUA_MATHLIBNAME, luaopen_math},
    {LUA_UTF8LIBNAME, luaopen_utf8},
    {NULL, NULL}
};

lua_State *bf_lua_new_sandbox(void) {
    lua_State *L = luaL_newstate();
    if (!L) {
        return NULL;
    }

    for (const luaL_Reg *lib = bf_safe_libs; lib->func != NULL; lib++) {
        luaL_requiref(L, lib->name, lib->func, 1);
        lua_pop(L, 1);
    }

    // Strip unsafe base functions to enforce strict data-only sandbox.
    static const char *blocked_globals[] = {
        "dofile",
        "loadfile",
        "load",
        "require",
        "collectgarbage",
        NULL
    };
    for (int i = 0; blocked_globals[i] != NULL; i++) {
        lua_pushnil(L);
        lua_setglobal(L, blocked_globals[i]);
    }

    return L;
}

void bf_lua_set_instruction_limit(lua_State *L, int max_instructions) {
    if (max_instructions > 0) {
        lua_sethook(L, bf_lua_timeout_hook, LUA_MASKCOUNT, max_instructions);
    }
}

void bf_lua_clear_instruction_limit(lua_State *L) {
    lua_sethook(L, NULL, 0, 0);
}

static void copy_lua_error(lua_State *L, char *err_buf, size_t err_buf_len) {
    if (!err_buf || err_buf_len == 0) {
        return;
    }
    const char *msg = lua_tostring(L, -1);
    if (!msg) {
        msg = "Unknown Lua error";
    }
    strncpy(err_buf, msg, err_buf_len - 1);
    err_buf[err_buf_len - 1] = '\0';
}

int bf_lua_load_and_run(lua_State *L, const char *code, size_t code_len, const char *chunk_name, char *err_buf, size_t err_buf_len) {
    int load_status = luaL_loadbufferx(L, code, code_len, chunk_name ? chunk_name : "protocol.lua", "t");
    if (load_status != LUA_OK) {
        copy_lua_error(L, err_buf, err_buf_len);
        lua_pop(L, 1);
        return load_status;
    }

    bf_lua_set_instruction_limit(L, 200000);
    int call_status = lua_pcall(L, 0, 0, 0);
    bf_lua_clear_instruction_limit(L);

    if (call_status != LUA_OK) {
        copy_lua_error(L, err_buf, err_buf_len);
        lua_pop(L, 1);
        return call_status;
    }

    return LUA_OK;
}

int bf_lua_syntax_check(const char *code, size_t code_len, const char *chunk_name, char *err_buf, size_t err_buf_len) {
    lua_State *L = bf_lua_new_sandbox();
    if (!L) {
        if (err_buf && err_buf_len > 0) {
            strncpy(err_buf, "Failed to allocate Lua state", err_buf_len - 1);
            err_buf[err_buf_len - 1] = '\0';
        }
        return LUA_ERRMEM;
    }

    int status = luaL_loadbufferx(L, code, code_len, chunk_name ? chunk_name : "protocol.lua", "t");
    if (status != LUA_OK) {
        copy_lua_error(L, err_buf, err_buf_len);
    }
    lua_close(L);
    return status;
}

int bf_lua_pcall(lua_State *L, int nargs, int nresults) {
    return lua_pcall(L, nargs, nresults, 0);
}

void bf_lua_pop(lua_State *L, int n) {
    lua_pop(L, n);
}

lua_Integer bf_lua_rawlen(lua_State *L, int idx) {
    return (lua_Integer)lua_rawlen(L, idx);
}

int bf_lua_isinteger(lua_State *L, int idx) {
    return lua_isinteger(L, idx);
}

const char *bf_lua_tostring(lua_State *L, int idx, size_t *len) {
    return lua_tolstring(L, idx, len);
}

void bf_lua_set_host_ctx(lua_State *L, void *ctx) {
    lua_pushlightuserdata(L, ctx);
    lua_setfield(L, LUA_REGISTRYINDEX, "bf_host_ctx");
}

void *bf_lua_get_host_ctx(lua_State *L) {
    lua_getfield(L, LUA_REGISTRYINDEX, "bf_host_ctx");
    void *ptr = lua_touserdata(L, -1);
    lua_pop(L, 1);
    return ptr;
}
