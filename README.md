# tigr_android_mcp

An MCP server that runs on the Android phone, written in Tigr, with a small PC launcher
(`tigrmcp`) that pushes and triggers it, in the way scrcpy does. Screenshots and UI dumps can be
limited to one region; cropping happens on the phone.

No third-party `.so`, `.dex` or `.apk`. The agent uses libc and the commands every phone already
has: `screencap`, `uiautomator`, `getprop`.

## Get it

Build from source with DaoMai 0.2.37 and a checkout of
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

## Use from the command line

```powershell
tigrmcp info -s <serial>
tigrmcp shot -s <serial> -o top.png --region 0,0,100%,25%
tigrmcp shot -s <serial> -o small.png --region 100,200,600,900 --scale 2
tigrmcp dump -s <serial> --region 0,70%,100%,30% --mode center
tigrmcp dump -s <serial> --contains search
```

`region` is `x,y,w,h`; each value is pixels or a percentage of the screen. A region that runs past
the edge is clipped. `mode` chooses which nodes belong to a region: `intersects` (default),
`center` (tap point inside) or `inside`.

## Library

```tigr
from android_mcp import parse_region, parse_nodes, format_nodes, encode_png
```

See [the documentation](android_mcp/docs/README.md).

## Limits

- Tried on one phone: Samsung SM-G990E, Android 16, arm64. The armv7 agent builds and has not
  been run.
- The launcher is Windows x64 only.
- `ui_dump` fails where `uiautomator dump` fails (animating screens, or another UiAutomation
  client such as uiautomator2 or Appium). Use `screenshot` there.
- No tap, swipe, typing, image search or video stream yet.
- Anyone who can run `adb` against the phone can run the agent; it has the shell user's rights.

Licence: MIT or Apache-2.0.
