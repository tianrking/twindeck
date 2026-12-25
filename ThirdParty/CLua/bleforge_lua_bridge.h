#ifndef BLEFORGE_LUA_BRIDGE_H
#define BLEFORGE_LUA_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Creates a new sandboxed Lua 5.4 state with only safe standard libraries
/// (base without dofile/loadfile/load, table, string, math, utf8, coroutine).
lua_State *bf_lua_new_sandbox(void);

/// Sets an instruction-count execution guard so infinite loops abort cleanly.
void bf_lua_set_instruction_limit(lua_State *L, int max_instructions);

/// Clears the instruction guard hook.
void bf_lua_clear_instruction_limit(lua_State *L);

/// Compiles and executes a Lua chunk from UTF-8 buffer.
/// Returns 0 on success; on failure returns non-zero and writes error into err_buf.
int bf_lua_load_and_run(lua_State *L, const char *code, size_t code_len, const char *chunk_name, char *err_buf, size_t err_buf_len);

/// Compiles only (syntax check without execution). Returns 0 if valid.
int bf_lua_syntax_check(const char *code, size_t code_len, const char *chunk_name, char *err_buf, size_t err_buf_len);

/// Helper wrappers for Lua macros that Swift cannot directly call.
int bf_lua_pcall(lua_State *L, int nargs, int nresults);
void bf_lua_pop(lua_State *L, int n);
lua_Integer bf_lua_rawlen(lua_State *L, int idx);
int bf_lua_isinteger(lua_State *L, int idx);
const char *bf_lua_tostring(lua_State *L, int idx, size_t *len);
void bf_lua_set_host_ctx(lua_State *L, void *ctx);
void *bf_lua_get_host_ctx(lua_State *L);

#ifdef __cplusplus
}
#endif

#endif /* BLEFORGE_LUA_BRIDGE_H */
