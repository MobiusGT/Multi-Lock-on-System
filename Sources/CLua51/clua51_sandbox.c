#include "include/CLua51.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "clua51_internal.h"
#include "lua/lauxlib.h"
#include "lua/lstate.h"
#include "lua/lua.h"
#include "lua/lualib.h"

/* Instructions between two looks at the limits. */
#define STEP 500
/* Turns of a C loop between two looks. */
#define WORK_STEP 20000
/* Memory that is asked for at once and makes a look at the clock worth it. */
#define LARGE_BLOCK 32768

typedef struct sandbox {
  clua51_limits limits;
  const clua51_host *host;
  size_t used;
  uint64_t instructions;
  uint64_t deadline;
  size_t work;
  int is_short_of_memory;
  /* Anything but CLUA51_OK ends the run. It never goes back. */
  clua51_status stopped;
  uint64_t random[4];
} sandbox;

static sandbox *sandbox_of(lua_State *L) {
  void *box = NULL;
  lua_getallocf(L, &box);
  return box;
}

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

/* ---- Limits ---- */

static void *allocate(void *context, void *block, size_t old_size, size_t new_size) {
  sandbox *box = context;
  if (new_size == 0) {
    free(block);
    box->used -= old_size;
    return NULL;
  }
  if (new_size > old_size) {
    size_t more = new_size - old_size;
    if (more > box->limits.memory - box->used) {
      box->is_short_of_memory = 1;
      return NULL;
    }
    /* Long text is copied without an instruction in between. Lua takes a refusal here as an error that ends the script. */
    if (more >= LARGE_BLOCK && box->stopped == CLUA51_OK && now() >= box->deadline) box->stopped = CLUA51_OUT_OF_TIME;
    if (more >= LARGE_BLOCK && box->stopped != CLUA51_OK) return NULL;
  }
  void *moved = realloc(block, new_size);
  if (moved == NULL) {
    /* Lua counts on every block that shrinks. */
    if (new_size <= old_size) return block;
    box->is_short_of_memory = 1;
    return NULL;
  }
  box->used += new_size;
  box->used -= old_size;
  return moved;
}

static void count(lua_State *L, lua_Debug *event);

static void look(lua_State *L, sandbox *box) {
  if (box->stopped == CLUA51_OK) {
    if (box->instructions >= box->limits.instructions) box->stopped = CLUA51_OUT_OF_INSTRUCTIONS;
    else if (now() >= box->deadline) box->stopped = CLUA51_OUT_OF_TIME;
    else if (box->host->is_cancelled(box->host->context)) box->stopped = CLUA51_CANCELLED;
  }
  if (box->stopped != CLUA51_OK) {
    /* A script may catch the error with `pcall`. From now on its next instruction raises it again, so no loop goes on. */
    lua_sethook(L, count, LUA_MASKCOUNT, 1);
    /*
    ** Without the handler of an `xpcall`: Lua would call it from here, inside the hook, where no other hook runs and so
    ** nothing would ever end a loop in it. `xpcall` and `pcall` put the handler of their caller back themselves.
    */
    L->errfunc = 0;
    luaL_error(L, "the script was stopped");
  }
}

static void count(lua_State *L, lua_Debug *event) {
  sandbox *box = sandbox_of(L);
  (void)event;
  box->instructions += STEP;
  look(L, box);
}

void clua51_work(lua_State *L, size_t units) {
  sandbox *box = sandbox_of(L);
  box->work += units;
  if (box->stopped == CLUA51_OK && box->work < WORK_STEP) return;
  box->work = 0;
  look(L, box);
}

/* ---- Random numbers ---- */

/*
** The generator of LuaJIT, which Aegisub runs on, and not `rand`, which the whole process shares: a combined Tausworthe
** generator with a period of 2^223. The same seed gives the same numbers in every run.
*/
static uint64_t random_step(sandbox *box) {
  static const int k[4] = {63, 58, 55, 47}, q[4] = {31, 19, 24, 21}, s[4] = {18, 28, 7, 8};
  uint64_t result = 0;
  int i;
  for (i = 0; i < 4; i++) {
    uint64_t z = box->random[i];
    z = (((z << q[i]) ^ z) >> (k[i] - s[i])) ^ ((z & (UINT64_MAX << (64 - k[i]))) << s[i]);
    result ^= z;
    box->random[i] = z;
  }
  return result;
}

static void random_seed(sandbox *box, double seed) {
  static const int low[4] = {1, 6, 9, 17};
  int i;
  for (i = 0; i < 4; i++) {
    uint64_t bits;
    seed = seed * 3.14159265358979323846 + 2.7182818284590452354;
    memcpy(&bits, &seed, sizeof bits);
    if (bits < ((uint64_t)1 << low[i])) bits += (uint64_t)1 << low[i];
    box->random[i] = bits;
  }
  for (i = 0; i < 10; i++) random_step(box);
}

static int l_random(lua_State *L) {
  int count = lua_gettop(L);
  uint64_t bits = (random_step(sandbox_of(L)) & 0x000fffffffffffffULL) | 0x3ff0000000000000ULL;
  double value;
  memcpy(&value, &bits, sizeof value);
  value -= 1;
  if (count == 1) {
    value = floor(value * luaL_checknumber(L, 1)) + 1;
  } else if (count > 1) {
    double first = luaL_checknumber(L, 1), last = luaL_checknumber(L, 2);
    value = floor(value * (last - first + 1)) + first;
  }
  lua_pushnumber(L, value);
  return 1;
}

static int l_randomseed(lua_State *L) {
  random_seed(sandbox_of(L), luaL_checknumber(L, 1));
  return 0;
}

/* ---- The host ---- */

static clua51_text text_at(lua_State *L, int place) {
  clua51_text text;
  text.bytes = luaL_checklstring(L, place, &text.length);
  return text;
}

/* No number of a script can be out of the range that the host works with. */
static int64_t whole_at(lua_State *L, int place) {
  double value = luaL_checknumber(L, place);
  if (isnan(value)) return 0;
  return (int64_t)fmax(-1e12, fmin(1e12, value));
}

static double real_at(lua_State *L, int place, double usual) {
  double value = luaL_optnumber(L, place, usual);
  return isfinite(value) ? value : usual;
}

/* name, size, bold, italic, scale x, scale y, spacing, text */
static int l_text_extents(lua_State *L) {
  const clua51_host *host = sandbox_of(L)->host;
  clua51_font font;
  clua51_extents result = {0, 0, 0, 0};
  clua51_text text;
  font.name = text_at(L, 1);
  font.size = real_at(L, 2, 0);
  font.bold = lua_toboolean(L, 3);
  font.italic = lua_toboolean(L, 4);
  font.scale_x = real_at(L, 5, 100);
  font.scale_y = real_at(L, 6, 100);
  font.spacing = real_at(L, 7, 0);
  text = text_at(L, 8);
  host->text_extents(host->context, &font, text, &result);
  lua_pushnumber(L, result.width);
  lua_pushnumber(L, result.height);
  lua_pushnumber(L, result.descent);
  lua_pushnumber(L, result.external_leading);
  return 4;
}

/* layer, start, end, style, actor, margin l, margin r, margin v, effect, text */
static int l_row(lua_State *L) {
  sandbox *box = sandbox_of(L);
  clua51_row row;
  row.layer = whole_at(L, 1);
  row.start_ms = whole_at(L, 2);
  row.end_ms = whole_at(L, 3);
  row.style = text_at(L, 4);
  row.actor = text_at(L, 5);
  row.margin_l = whole_at(L, 6);
  row.margin_r = whole_at(L, 7);
  row.margin_v = whole_at(L, 8);
  row.effect = text_at(L, 9);
  row.text = text_at(L, 10);
  if (!box->host->row(box->host->context, &row)) {
    if (box->stopped == CLUA51_OK) box->stopped = CLUA51_TOO_MUCH_OUTPUT;
    look(L, box);
  }
  return 0;
}

/* level, message */
static int l_log(lua_State *L) {
  const clua51_host *host = sandbox_of(L)->host;
  host->log(host->context, (int)whole_at(L, 1), text_at(L, 2));
  return 0;
}

/* ---- A run ---- */

typedef struct run {
  const clua51_chunk *chunks;
  size_t count;
  clua51_text input;
} run;

static void remove_field(lua_State *L, const char *table, const char *name) {
  lua_getglobal(L, table);
  lua_pushnil(L);
  lua_setfield(L, -2, name);
  lua_pop(L, 1);
}

static void open_libraries(lua_State *L) {
  static const luaL_Reg libraries[] = {{"", luaopen_base}, {"table", luaopen_table}, {"string", luaopen_string}, {"math", luaopen_math}};
  /* They read files, load binary code, reach the garbage collector or write to the output of the app. */
  static const char *const removed[] = {"dofile", "loadfile", "collectgarbage", "gcinfo", "newproxy", "print"};
  size_t i;
  for (i = 0; i < sizeof libraries / sizeof *libraries; i++) {
    lua_pushcfunction(L, libraries[i].func);
    lua_pushstring(L, libraries[i].name);
    lua_call(L, 1, 0);
  }
  for (i = 0; i < sizeof removed / sizeof *removed; i++) {
    lua_pushnil(L);
    lua_setglobal(L, removed[i]);
  }
  remove_field(L, "string", "dump");

  lua_getglobal(L, "math");
  lua_pushcfunction(L, l_random);
  lua_setfield(L, -2, "random");
  lua_pushcfunction(L, l_randomseed);
  lua_setfield(L, -2, "randomseed");
  lua_pop(L, 1);

  lua_register(L, "mls_text_extents", l_text_extents);
  lua_register(L, "mls_row", l_row);
  lua_register(L, "mls_log", l_log);
}

static int protected_run(lua_State *L) {
  const run *work = lua_touserdata(L, 1);
  size_t i;
  open_libraries(L);
  for (i = 0; i < work->count; i++) {
    const clua51_chunk *chunk = &work->chunks[i];
    if (luaL_loadbuffer(L, chunk->source, chunk->length, chunk->name) != 0) return lua_error(L);
    lua_pushlstring(L, work->input.bytes, work->input.length);
    lua_call(L, 1, 0);
  }
  return 0;
}

static void copy_message(lua_State *L, char *message, size_t size) {
  /* A string only: turning anything else into one could need memory that isn't there. */
  const char *text = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : "the script raised an error without a message";
  if (size > 0) strlcpy(message, text, size);
}

clua51_status clua51_run(
  const clua51_limits *limits, const clua51_host *host, const clua51_chunk *chunks, size_t chunk_count, clua51_text input,
  char *message, size_t message_size
) {
  sandbox box = {.limits = *limits, .host = host, .stopped = CLUA51_OK};
  run work = {chunks, chunk_count, input};
  clua51_status status;
  lua_State *L;
  int result;
  if (message_size > 0) message[0] = '\0';
  box.deadline = now() + limits->nanoseconds;
  random_seed(&box, 0);
  L = lua_newstate(allocate, &box);
  if (L == NULL) return CLUA51_OUT_OF_MEMORY;
  /* New coroutines inherit the hook. */
  lua_sethook(L, count, LUA_MASKCOUNT, STEP);
  result = lua_cpcall(L, protected_run, &work);
  if (box.stopped != CLUA51_OK) status = box.stopped;
  else if (result == 0) status = CLUA51_OK;
  else if (box.is_short_of_memory) status = CLUA51_OUT_OF_MEMORY;
  else status = CLUA51_FAILED;
  if (result != 0) copy_message(L, message, message_size);
  lua_close(L);
  return status;
}
