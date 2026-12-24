# Module map

| Path | Role |
| --- | --- |
| `android_mcp/region.tg` | region parsing |
| `android_mcp/uidump.tg` | UI XML parsing, region filter, text output |
| `android_mcp/selector.tg` | uiautomator2-style selectors over parsed nodes |
| `android_mcp/gesture.tg` | gestures as checked touch event lists |
| `android_mcp/jsonio.tg` | JSON reader and writer, linear on large input |
| `android_mcp/png.tg`, `pngread.tg` | PNG writer and reader |
| `android_mcp/match.tg` | image-in-image search |
| `android_mcp/httpreq.tg` | HTTP request parsing and checks |
| `android_mcp/inputargs.tg` | input argument checks and quoting |
| `agent/tigr_agent.tg` | on-phone MCP server and one-shot commands (android-arm64, armv7) |
| `agent/libc.tg` | the shared libc declarations |
| `agent/display.tg` | screen size, rotation, command output |
| `agent/screen.tg`, `stream.tg` | capture, templates, waiting for the screen |
| `agent/ocr.tg` | screen text: grey frame, OCR, waiting for a string |
| `agent/uinput.tg` | the virtual touch screen |
| `agent/input.tg`, `apps.tg` | gestures, keys and text; apps and screen state |
| `agent/http.tg` | HTTP transport |
| `cli/tigrmcp.tg` | PC launcher (windows-x64) |
| `tools/build.ps1` | builds the three binaries |
| `tests/` | host tests, device matrix, benchmark, double-click measurement |

The core imports nothing from `agent/` or `cli/`.

## Dependencies

`tigr_ocr_android` (used by `agent/ocr.tg` and `agent/tigr_agent.tg`). The `android_mcp` package itself imports no module.

## Sources

Written for this project. Tool and selector names follow uiautomator2 (MIT); no code was copied
from it, minicap, minitouch, YADB or scrcpy. The feature set (region capture, dump filtering)
follows the owner's earlier DaoMai automation stub.

## Compiler notes (DaoMai 0.2.37)

Found on android-arm64 and worked around here:

- `int` in an `@extern` signature garbles arguments on armv7: use `i32` and `usize`.
- Arithmetic on `usize` fails to build for arm64 (`fx_add`): add in `int`, then convert.
- A `str` argument to an `@extern` function corrupts the arguments after it: pass it alone, or
  `strdup` it first.
- A `str` whose length is a multiple of 16 can reach C without a terminator: append `chr(0)`.
- Walking or indexing a `str` built with `+` or slicing costs O(n^2); strings from `join` are
  fast.
- Passing a large `bytearray` to an `@extern` function is slow (10 MB `memcpy` took 230 ms, a
  plain loop over the same pixels 60 ms).
- Returning the `bytearray` field of a dropped object yields a freed buffer: copy it first.
