# macOS

> [!WARNING]
> **Work in progress.** The macOS port builds QtNative and its Qt bundle for Apple Silicon (`osx-arm64`) in CI
> (`.github/workflows/macos.yml`). Running an exported patch on a Mac is not confirmed yet.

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

On a Mac with the Xcode command line tools, CMake and Ninja (`brew install cmake ninja`):

```bash
tools/setup-qt.sh          # Qt 6.12 for macOS into ~/Qt (universal install)
tools/build-native.sh      # libvlqt.dylib into runtimes/osx-arm64/native
tools/deploy-mac.sh        # Qt bundle next to it
```

`deploy-mac.sh` copies the Qt frameworks flat (`native/QtCore`, no `.framework` folders and no symlinks, which NuGet
and the exporter would not keep), thins every binary to arm64, gives each one a single `@loader_path` LC_RPATH and an
ad-hoc signature (`codesign -s -`), which Apple Silicon needs after the load commands changed.

## What macOS does differently

- **Main thread.** AppKit works only on the main thread of the process. A console export runs vvvv's main loop there,
  so QtNative creates Qt on it. QtNative logs an error when it starts on another thread with the cocoa platform.
- **Paths** are compared case-insensitively, as APFS does by default.

## Open points

- First run of an exported patch on a Mac (window, input, Retina scale).
- Window pins: fullscreen (Spaces), borderless, positions near the menu bar.
- Live window resize: Cocoa runs a nested run loop while a window is dragged, so frames may stall.
- Cmd+Q in an export that something else keeps alive.
- License check of the bundle (`check-licenses.sh` knows only Linux names; `deploy-mac.sh` checks a deny list).
- `osx-arm64` in `build.yml` and in the package.
