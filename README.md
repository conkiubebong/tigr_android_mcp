# tigr_android_mcp

An MCP server that runs on the Android phone, written in Tigr, with a small PC launcher
(`tigrmcp`) that pushes and triggers it, in the way scrcpy does. It looks at the screen, finds
elements, images and text (its own OCR), and touches the phone through a virtual multi-touch screen.

No third-party `.so`, `.dex` or `.apk`. The one Tigr module it needs is
[tigr_ocr_android](https://github.com/conkiubebong/tigr_ocr_android). The agent uses libc and the
commands every phone already has: `screencap`, `uiautomator`, `uinput`, `input`, `am`, `pm`.

## Speed

Median round trip through `tigrmcp run` over USB on a Samsung SM-G990E (Android 16), from
`tests/bench.ps1`:

| Operation | v0.1.1 | v0.2.0 |
| --- | --- | --- |
| click | 44 ms | 15 ms |
| 100 clicks in a row | 5.4 s | 1.6 s |
| `device_info` | 335 ms | 111 ms |
| full screenshot | 619 ms | 287 ms |
| 400x300 region screenshot | 329 ms | 176 ms |
| `find_image` by name | 879 ms | 576 ms |
| 100 KB request | 10.3 s | 22 ms |

`dump_hierarchy` takes about 3 s: that time is spent inside Android's `uiautomator`. `screen_text` (v0.4.0) reads a
Settings screen from pixels in 571 ms (median of 10, 436 to 702 ms, `tests/device_matrix.ps1`);
that time includes the capture.

## Get it

Download `tigrmcp-<version>-windows-x64.zip` from the
[latest release](https://github.com/conkiubebong/tigr_android_mcp/releases/latest) and unzip it.

Or build from source with DaoMai 0.2.41 or later, with `tigr_ocr_android` cloned next to this repository (or
`TIGR_OCR` set to its folder):

```powershell
powershell -ExecutionPolicy Bypass -File tools\build.ps1
```

`work\dist` then holds `tigrmcp.exe`, `tigr-agent-arm64` and `tigr-agent-armv7`. Keep the three
files together. USB debugging must be on; `adb` is taken from `TIGRMCP_ADB`, the Android SDK, or
`PATH`.

## Use with an MCP client

```sh
claude mcp add android -- C:\path\to\tigrmcp.exe run -s <serial>
```

`run` speaks MCP over `adb shell`, so no port is opened and the agent exits with the connection.
It works the same over wireless debugging (`adb connect`).

### Look

| Tool | Arguments | Result |
| --- | --- | --- |
| `device_info` | | model, Android, ABI, screen size, orientation, touch backend |
| `device_state` | | `key=value` lines: battery, saver, Wi-Fi, Bluetooth, airplane mode, data, location, brightness, screen timeout, font scale, dark theme, volumes, storage, time zone, model, Android; about 0.65 s on an SM-G990E |
| `open_page` | `page`: settings, battery, storage, display, screen_timeout, text_size, dark_theme, sound, network, bluetooth, location, date_time, about, all_apps, notifications | opens that Settings page directly, about 0.4 s |
| `screenshot` | `region`, `scale` (1..8) | PNG image |
| `dump_hierarchy` | `region`, `mode`, `contains`, `all`, `xml` | one line per node with tap point |
| `screen_text` | `region`, `min_confidence`, `words` | every text line read from the pixels, with tap point; `words` adds each word |
| `find_text` | `text`, `exact`, `instance`, `region`, `timeout` | the box of the words that hold the text |
| `click_text` | as `find_text` | taps those words |
| `wait_screen` | `mode` (`change`, `stable`), `region`, `stable`, `timeout` | state and time taken |

The text tools use OCR, so they work where `uiautomator dump` does not: games, canvases, video
overlays, animating screens. They ignore letter case and allow one wrong letter in eight.
`find_text` and `click_text` aim at the words asked for, so a link inside a sentence is tapped where
it is, not in the middle of the line.

### Elements and images

A selector is any of `text`, `textContains`, `textStartsWith`, `description`,
`descriptionContains`, `resourceId`, `className`, `clickable`, plus `instance` (from 0),
`region` and `timeout`. The names follow uiautomator2.

| Tool | Extra arguments |
| --- | --- |
| `find_element`, `click_element` | |
| `long_click_element` | `duration` |
| `set_text` | `value` |
| `wait_element` | `gone` |
| `save_template` | `name`, `region` |
| `find_image`, `click_image` | `name` or `template_base64`, `region`, `tolerance`, `timeout` |

### Touch, keys and apps

Coordinates are pixels, or a ratio of the screen when below 1. Times are seconds. Both follow the
current orientation.

| Tool | Arguments |
| --- | --- |
| `click`, `double_click`, `long_click` | `x`, `y`, `duration` |
| `swipe` | `fx`, `fy`, `tx`, `ty`, `duration`, `steps` |
| `swipe_points` | `points` (`[[x,y],...]`), `duration` |
| `drag` | `sx`, `sy`, `ex`, `ey`, `duration` |
| `pinch` | `from`, `to` (finger distance), `cx`, `cy`, `duration` |
| `press` | `key` and `long_press`, or `keys` held together |
| `send_keys` | `text` (ASCII), `clear` |
| `app_start`, `app_stop`, `app_clear` | `package` (`app_clear` deletes the app's data) |
| `app_current`, `app_list` | `system` |
| `open_notification` | `close` |
| `screen_on`, `screen_off` | |

`run --tools full` adds `touch_events`, for gestures you build yourself:

```json
{"events": [{"a": "down", "x": 300, "y": 1500},
            {"a": "down", "id": 1, "x": 700, "y": 1500, "wait": 0.05},
            {"a": "move", "x": 200, "y": 1500},
            {"a": "move", "id": 1, "x": 800, "y": 1500, "wait": 0.05},
            {"a": "up"}, {"a": "up", "id": 1}]}
```

The v0.1 names `tap`, `long_press`, `key`, `type_text` and `ui_dump` still work.

### How touches are sent

The server keeps one Android `uinput` process open and writes events to it, so a touch does not
pay the start-up cost of `input` and several fingers are possible. If `uinput` is missing or
fails, gestures fall back to `input` (one finger only); `run --backend input` forces that.
`device_info` reports which one is in use.

## Use from the command line

```powershell
tigrmcp info -s <serial>
tigrmcp shot -s <serial> -o top.png --region 0,0,100%,25%
tigrmcp dump -s <serial> --contains search
tigrmcp call -s <serial> app_start '{\"package\":\"com.android.settings\"}'
```

`call` runs one tool and uses `input` for touches. Windows PowerShell 5.1 splits a JSON argument
that contains a space; write such a call as
`tigrmcp --% call -s <serial> send_keys "{\"text\":\"hello world\"}"`.

## MCP over HTTP (Wi-Fi)

```powershell
tigrmcp start -s <serial>          # 127.0.0.1 on the phone, forwarded to the PC (port 8790)
tigrmcp start -s <serial> --wifi   # listens on the phone's Wi-Fi address
tigrmcp stop -s <serial>
```

`start` prints the token; every request needs `Authorization: Bearer <token>`. The token stays in
`/data/local/tmp/tigr-token` until you delete it. HTTP is not encrypted: use `--wifi` only on a
network you trust, never on an open one you do not control.

`region` is `x,y,w,h`; each value is pixels or a percentage of the screen. A region that runs past
the edge is clipped. `mode` chooses which nodes belong to a region: `intersects` (default),
`center` (tap point inside) or `inside`.

## Library

```tigr
from android_mcp import parse_region, parse_nodes, format_nodes, encode_png
from android_mcp.gesture import path, pinch, check_events
```

See [the documentation](android_mcp/docs/README.md).

## Tests

```powershell
powershell -File tests\run_tests.ps1                          # on the PC
powershell -File tests\device_matrix.ps1 -Serial <serial>     # on a phone
powershell -File tests\bench.ps1 -Serial <serial> -Cli work\dist\tigrmcp.exe
```

The device matrix sends real touches and keys, opens Settings and Play Store, force-stops them
and rotates the screen, so run it only on a phone you may touch.

## Limits

- Tried on one phone: Samsung SM-G990E, Android 16, arm64. The armv7 agent was run on that phone
  only.
- The launcher is Windows x64 only.
- `dump_hierarchy` and the element tools fail where `uiautomator dump` fails (animating screens,
  or another UiAutomation client such as uiautomator2 or Appium). Use images there.
- The text tools read upright rendered text on a fairly plain background, not photographs or
  rotated text. Look-alikes such as `l`, `I` and `1` can be confused.
- `send_keys` sends ASCII only; Vietnamese and other non-ASCII text is refused.
- `input` reports success even for an unknown key name, so check the screen after acting.
- `find_image` does not scale or rotate the template. A difference concentrated in one small
  spot can be missed.
- No video stream: `wait_screen` polls `screencap`.
- No real MCP client has been run against the HTTP transport.
- Anyone who can run `adb` against the phone can run the agent; it has the shell user's rights.

Licence: MIT or Apache-2.0.
