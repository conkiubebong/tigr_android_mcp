# tigr_android_mcp

An MCP server that runs on the Android phone, written in Tigr, with a small PC launcher
(`tigrmcp`) that pushes and triggers it, in the way scrcpy does. Screenshots and UI dumps can be
limited to one region; cropping happens on the phone.

No third-party `.so`, `.dex` or `.apk`. The agent uses libc and the commands every phone already
has: `screencap`, `uiautomator`, `getprop`.

## Get it

Download `tigrmcp-<version>-windows-x64.zip` from the
[latest release](https://github.com/conkiubebong/tigr_android_mcp/releases/latest) and unzip it.

Or build from source with DaoMai 0.2.37 and a checkout of
[tigr_json](https://github.com/conkiubebong/tigr_json) beside this folder:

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

| Tool | Arguments | Result |
| --- | --- | --- |
| `device_info` | | model, Android, SDK, ABI, screen size |
| `screenshot` | `region`, `scale` (1..8) | PNG image |
| `ui_dump` | `region`, `mode`, `contains`, `all` | one line per node with tap point |
| `save_template` | `name`, `region` | keeps a crop on the phone |
| `find_image` | `name` or `template_base64`, `region`, `tolerance`, `max_results`, `timeout_ms` | tap point, bounds, score |
| `wait_screen` | `mode` (`change`, `stable`), `region`, `stable_ms`, `timeout_ms` | state and time taken |
| `tap`, `long_press` | `x`, `y`, `duration_ms` | |
| `swipe` | `x1`, `y1`, `x2`, `y2`, `duration_ms` | |
| `key` | `key`, `long_press` | |
| `type_text` | `text` (ASCII) | |

## Use from the command line

```powershell
tigrmcp info -s <serial>
tigrmcp shot -s <serial> -o top.png --region 0,0,100%,25%
tigrmcp shot -s <serial> -o small.png --region 100,200,600,900 --scale 2
tigrmcp dump -s <serial> --region 0,70%,100%,30% --mode center
tigrmcp dump -s <serial> --contains search
```

Any other tool runs with `call`:

```powershell
tigrmcp call -s <serial> save_template '{\"name\":\"ok\",\"region\":\"100,200,300,90\"}'
tigrmcp call -s <serial> find_image '{\"name\":\"ok\",\"timeout_ms\":5000}'
```

Windows PowerShell 5.1 splits a JSON argument that contains a space. Write such a call as
`tigrmcp --% call -s <serial> type_text "{\"text\":\"hello world\"}"`.

## MCP over HTTP (Wi-Fi)

```powershell
tigrmcp start -s <serial>          # 127.0.0.1 on the phone, forwarded to the PC (port 8790)
tigrmcp start -s <serial> --wifi   # listens on the phone's Wi-Fi address
tigrmcp stop -s <serial>
```

`start` prints the token; every request needs `Authorization: Bearer <token>`. The token stays in
`/data/local/tmp/tigr-token` until you delete it. HTTP is not encrypted: use `--wifi` only on a
network you trust.

`region` is `x,y,w,h`; each value is pixels or a percentage of the screen. A region that runs past
the edge is clipped. `mode` chooses which nodes belong to a region: `intersects` (default),
`center` (tap point inside) or `inside`.

## Library

```tigr
from android_mcp import parse_region, parse_nodes, format_nodes, encode_png
```

See [the documentation](android_mcp/docs/README.md).

## Limits

- Tried on one phone: Samsung SM-G990E, Android 16, arm64.
- The launcher is Windows x64 only.
- `ui_dump` fails where `uiautomator dump` fails (animating screens, or another UiAutomation
  client such as uiautomator2 or Appium). Use `screenshot` there.
- `type_text` sends ASCII only; Vietnamese and other non-ASCII text is refused.
- `input` reports success even for an unknown key name, so check the screen after acting.
- `find_image` does not scale or rotate the template. A difference concentrated in one small
  spot can be missed.
- No video stream: `wait_screen` polls `screencap`.
- Large requests are slow to parse: 20 KB takes about 0.4 s, 100 KB about 10 s. For a big
  template use `save_template` and pass its `name` instead of `template_base64`.
- `tests/device_matrix.ps1 -Serial <serial>` runs the on-device checks. It sends real input, so
  run it only on a phone you may touch.
- The armv7 agent was run on an arm64 phone only; `--wifi` and a real MCP client over HTTP are
  untested.
- Anyone who can run `adb` against the phone can run the agent; it has the shell user's rights.

Licence: MIT or Apache-2.0.
