# CLua51

Lua 5.1.5 for karaoke templates, in a closed box. `include/CLua51.h` is all that Swift sees of it: one call that runs chunks of source text in a new interpreter and ends it.

## Where it comes from

`lua/` is from <https://www.lua.org/ftp/lua-5.1.5.tar.gz>, SHA-256 `2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333`. Its license is in `COPYRIGHT`.

These files of `src/` are left out, so none of their code is in the app:

| File | Why |
| --- | --- |
| `loslib.c`, `liolib.c`, `ldblib.c`, `loadlib.c` | `os`, `io`, `debug`, `package` and `require` |
| `lundump.c`, `ldump.c` | Precompiled chunks, which can break out of Lua 5.1. `clua51_nobytecode.c` refuses them |
| `linit.c`, `lua.c`, `luac.c`, `print.c` | They open every library, or are programs |

## Changes to `lua/`

Each one is marked with `MLS`. Every other file is the same as in the archive, to the byte.

| File | Change |
| --- | --- |
| `ldo.c` | The fix for CVE-2014-5461, a write past the end of the stack |
| `lstrlib.c` | A limit on how deep a pattern may nest, as in Lua 5.2. Loops of `find`, `match`, `gsub` and `rep` count as work |
| `ltablib.c` | Loops of `insert`, `remove`, `sort` and `maxn` count as work |
| `lbaselib.c` | The sum in `unpack` that guards the size of the stack can't overflow, which C leaves undefined. Text for `load` and `loadstring` counts as work |
| `ltable.c` | The same overflow in the search for a number |

## Limits

`clua51_sandbox.c` holds them all:

- **Memory:** an allocator of its own with a ceiling.
- **Time and instructions:** a hook looks every 500 instructions. C loops, which no hook sees, look too. After a limit is reached, every instruction raises the error again, so `pcall` can't catch it for good, and the handler of an `xpcall` is never asked.
- **Names:** `dofile`, `loadfile`, `collectgarbage`, `gcinfo`, `newproxy`, `print` and `string.dump` are removed before the first chunk runs.
- **Numbers:** `math.random` belongs to one run and starts the same way each time.
