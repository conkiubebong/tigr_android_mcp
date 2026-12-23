# Module map

| Path | Role |
| --- | --- |
| `android_mcp/region.tg` | region parsing |
| `android_mcp/uidump.tg` | UI XML parsing, region filter, text output |
| `android_mcp/png.tg` | PNG writer |
| `android_mcp/match.tg`, `pngread.tg` | image-in-image search and PNG reading |
| `android_mcp/httpreq.tg` | HTTP request parsing and checks |
| `android_mcp/inputargs.tg` | input argument checks and quoting |
| `agent/tigr_agent.tg` | on-phone MCP server and one-shot commands (android-arm64, armv7) |
| `agent/libc.tg` | the shared libc declarations |
| `agent/screen.tg`, `stream.tg` | capture, templates, waiting for the screen |
| `agent/input.tg`, `http.tg` | input commands, HTTP transport |
| `cli/tigrmcp.tg` | PC launcher (windows-x64) |
| `tools/build.ps1` | builds the three binaries |
| `tests/` | core tests (host) |

The core imports nothing from `agent/` or `cli/`.

## Dependencies

| Module | Used by |
| --- | --- |
| `tigr_json` v0.4.4 | `agent/tigr_agent.tg` |

## Sources

Written for this project. The feature set (region capture, dump filtering) follows the owner's
earlier DaoMai automation stub; no code was copied from it or from minicap, minitouch, YADB or
scrcpy.

## Compiler notes (DaoMai 0.2.37, android-arm64)

- `int` in an `@extern` signature garbles arguments on armv7: use `i32` and `usize`.
- Arithmetic on `usize` fails to build for arm64 (`fx_add`): add in `int`, then convert.
- A `str` argument to an `@extern` function corrupts the arguments after it: pass it alone, or
  `strdup` it first.
- Returning the `bytearray` field of a dropped object yields a freed buffer: copy it first.
- `tigr_json_value` does not build (`rt.str_repeat` unsupported), so the agent uses `tigr_json`'s
  `parse_object`.
