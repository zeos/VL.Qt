# macOS

> [!WARNING]
> **Work in progress.** QtNative and its Qt bundle build on Apple Silicon (`osx-arm64`) and the unit tests pass there.
> Running an exported patch on a Mac is not confirmed yet.

As on [Linux](linux.md), VL.Qt runs on macOS in exported apps only: the vvvv editor runs on Windows. An exported console
app opens its own Qt window, drawn with Metal. `VL.Qt.Stride` and `VL.Qt.Audio` stay Windows only; the plain `Video`
element plays its sound through Qt.

## Export

Prepare the patch as for Linux ([Prepare the patch](linux.md#1-prepare-the-patch): a `KeepAppAlive` in the
Application patch), then export with:

| Setting | Value |
|---|---|
| Output type | `Exe` (console application) |
| Target framework | `net10.0` |
| Runtime identifier | `osx-arm64` |

With the VL.Qt package, the export also gets `setup.sh`, `Start <App>.command` and `<App>-osx-arm64.zip` next to the
app folder (the same scheme as VL.Skia.Renderer.CrossPlatform). Copy the zip to the Mac and unpack it there: it keeps
the executable bits. A folder copied straight from Windows loses them, so run `bash setup.sh` in it once; it also clears
Gatekeeper's quarantine flag. Then double-click `Start <App>.command` or run `./<App>`. The app is not signed, so the
first double-click may need right-click > Open. `<VLQtMacStart>false</VLQtMacStart>` in the patch's `.props` turns the
scripts and the zip off.

## Building the macOS runtime from source

The release package does not contain `osx-arm64` yet. Build it on a Mac: [macOS for contributors](contributing/macos.md).

## What macOS does differently

- **Main thread.** AppKit works only on the main thread of the process. A console export runs vvvv's main loop there,
  so QtNative creates Qt on it. QtNative logs an error when it starts on another thread with the cocoa platform.
- **Paths** are compared case-insensitively, as APFS does by default.
- **Fullscreen** moves the window into a Space of its own, with an animation of about a second. A change of the
  `Fullscreen` pin during that animation waits for its end, so a quick on and off ends in the state the pin has last.
- **Keyboard focus.** The built-in Button, CheckBox, Switch and Slider take the focus on a click as on Windows, unlike native Mac controls. Controls in your own QML files keep the macOS default (focus by Tab only).

## Open points

- First run of an exported patch on a Mac (window, input, Retina scale).
- Window pins: borderless, positions near the menu bar; closing a window while it is fullscreen.
- Live window resize: Cocoa runs a nested run loop while a window is dragged, so frames may stall.
- Cmd+Q in an export that something else keeps alive.
- `osx-arm64` in `build.yml` and in the package.
