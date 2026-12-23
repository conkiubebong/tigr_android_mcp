# android_mcp core

Portable functions, no operating system calls.

- [Regions](#regions)
- [UI dump and selectors](#ui-dump-and-selectors)
- [Gestures](#gestures)
- [JSON](#json)
- [PNG and image search](#png-and-image-search)

## Regions

`parse_region(text, width, height) -> Region` reads `x,y,w,h` (pixels or percent), clips it to the
screen and raises `ValueError` when it is malformed or empty. Empty text is the whole screen.

## UI dump and selectors

`parse_nodes(xml)` reads `uiautomator dump` XML. `format_nodes(nodes, region, mode, contains,
everything)` returns one line per node; `in_region(node, region, mode)` is the region test.
`android_mcp.selector` has `Selector` and `select(nodes, selector, region)`.

## Gestures

`android_mcp.gesture` builds lists of `TouchEvent` (`click`, `double_click`, `path`, `pinch`) and
`check_events(events, width, height)` rejects a bad list before anything is sent.

## JSON

`android_mcp.jsonio` has `parse_json(bytearray) -> Json` and `quote_json(str) -> str`.

## PNG and image search

`encode_png(rows, width, height)` writes an RGB8 PNG; `read_png` reads one back;
`find_matches` looks for a small RGB image inside a screen buffer.

## Example

```tigr
from android_mcp import parse_region
from android_mcp.gesture import path, check_events

def main() -> None:
    area = parse_region("0,50%,100%,50%", 1080, 2340)
    events = path([[540, 1800], [540, 900]], 300)
    check_events(events, 1080, 2340)
    print(str(area.y) + " " + str(len(events)))

main()
```
