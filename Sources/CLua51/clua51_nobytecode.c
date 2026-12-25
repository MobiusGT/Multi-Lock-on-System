/*
** Takes the place of lundump.c and ldump.c of Lua, which are left out: the check of precompiled chunks in Lua 5.1 can be
** tricked into reading and writing any memory. Here a chunk is source text or nothing.
*/

#include <string.h>

#define LUA_CORE

#include "lua/lua.h"

#include "lua/ldo.h"
#include "lua/lobject.h"
#include "lua/lundump.h"

Proto *luaU_undump(lua_State *L, ZIO *Z, Mbuffer *buff, const char *name) {
  (void)Z;
  (void)buff;
  (void)name;
  luaO_pushfstring(L, "precompiled chunks are not allowed");
  luaD_throw(L, LUA_ERRSYNTAX);
  return NULL;
}

void luaU_header(char *h) { memset(h, 0, LUAC_HEADERSIZE); }

int luaU_dump(lua_State *L, const Proto *f, lua_Writer w, void *data, int strip) {
  (void)L;
  (void)f;
  (void)w;
  (void)data;
  (void)strip;
  return 1;
}
