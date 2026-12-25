#ifndef clua51_internal_h
#define clua51_internal_h

#include <stddef.h>

#include "lua/lua.h"

/* How deep the pattern matcher may call itself, as in Lua 5.2 and later. */
#define CLUA51_MAX_MATCH_DEPTH 200

/* C code that can run for long without a Lua instruction calls this in its loop, so the limits hold there too. */
void clua51_work(lua_State *L, size_t units);

#endif
