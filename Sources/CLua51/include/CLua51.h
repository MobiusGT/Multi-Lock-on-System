#ifndef CLUA51_H
#define CLUA51_H

#include <stddef.h>
#include <stdint.h>

/*
** One closed run of Lua 5.1.5. A run has its own interpreter, no files, no processes, no libraries to load and no debug access,
** and it stops at its limits. See README.md.
*/

typedef enum clua51_status {
  CLUA51_OK = 0,
  /* The script is wrong or raised an error. */
  CLUA51_FAILED,
  CLUA51_OUT_OF_MEMORY,
  CLUA51_OUT_OF_TIME,
  CLUA51_OUT_OF_INSTRUCTIONS,
  CLUA51_CANCELLED,
  /* The host took no more rows. */
  CLUA51_TOO_MUCH_OUTPUT
} clua51_status;

typedef struct clua51_limits {
  /* All memory of the interpreter together, in bytes. */
  size_t memory;
  uint64_t instructions;
  uint64_t nanoseconds;
} clua51_limits;

/* Text is UTF-8 with its length, and lives only until the call returns. */
typedef struct clua51_text {
  const char *bytes;
  size_t length;
} clua51_text;

/* What `aegisub.text_extents` asks for. */
typedef struct clua51_font {
  clua51_text name;
  double size;
  double scale_x;
  double scale_y;
  double spacing;
  int bold;
  int italic;
} clua51_font;

typedef struct clua51_extents {
  double width;
  double height;
  double descent;
  double external_leading;
} clua51_extents;

/* One line that a script made. */
typedef struct clua51_row {
  int64_t layer;
  int64_t start_ms;
  int64_t end_ms;
  int64_t margin_l;
  int64_t margin_r;
  int64_t margin_v;
  clua51_text style;
  clua51_text actor;
  clua51_text effect;
  clua51_text text;
} clua51_row;

/* The other side of a run. No call may use Lua, so none can be left by a jump. */
typedef struct clua51_host {
  void *context;
  void (*text_extents)(void *context, const clua51_font *font, clua51_text text, clua51_extents *result);
  /* 0 ends the run. */
  int (*row)(void *context, const clua51_row *row);
  void (*log)(void *context, int level, clua51_text message);
  int (*is_cancelled)(void *context);
} clua51_host;

typedef struct clua51_chunk {
  /* For messages. */
  const char *name;
  const char *source;
  size_t length;
} clua51_chunk;

/*
** Runs the chunks one after another in a new interpreter. Each gets `input` as its only argument. An error message goes to
** `message`, cut to its size.
*/
clua51_status clua51_run(
  const clua51_limits *limits, const clua51_host *host, const clua51_chunk *chunks, size_t chunk_count, clua51_text input,
  char *message, size_t message_size
);

#endif
