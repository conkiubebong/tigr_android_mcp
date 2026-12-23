# android_mcp core

Portable functions, no operating system calls.

- [Regions](#regions)
- [UI dump](#ui-dump)
- [PNG](#png)

## Regions

`parse_region(text, width, height) -> Region` reads `x,y,w,h` (pixels or percent), clips it to the
screen and raises `ValueError` when it is malformed or empty. Empty text is the whole screen.

## UI dump

`parse_nodes(xml)` reads `uiautomator dump` XML. `format_nodes(nodes, region, mode, contains,
everything)` returns one line per node; `in_region(node, region, mode)` is the region test.

## PNG

`encode_png(rows, width, height) -> bytearray` writes an RGB8 PNG. `rows` holds `height` rows of one
zero filter byte followed by `width * 3` bytes.

## Example

```tigr
from android_mcp import parse_region

def main() -> None:
    area = parse_region("0,50%,100%,50%", 1080, 2340)
    print(str(area.y) + " " + str(area.h))

main()
```
