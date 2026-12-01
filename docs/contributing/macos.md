# macOS for contributors

Building the macOS runtime, running the tests on a Mac and what is known not to work yet. Exporting for macOS, for
users: [macOS](../macos.md).

## Building the macOS runtime from source

On an Apple Silicon Mac with the Xcode command line tools, CMake, Ninja (`brew install cmake ninja`) and the .NET 10 SDK:

```bash
tools/setup-qt.sh          # once: Qt 6.12 for macOS into ~/Qt (universal install, about 2 minutes)
tools/build-native.sh      # libvlqt.dylib into runtimes/osx-arm64/native
tools/deploy-mac.sh        # Qt bundle next to it, then trim-mac.sh and check-licenses.sh
tools/test-mac.sh --skip-native   # SmokeTest + unit tests
```

The scripts mirror the Linux ones (`deploy-linux.sh`, `trim-linux.sh`, `test-linux.sh`) and run with the bash 3.2 of
macOS. `check-licenses.sh` checks both platforms: a bundle with `libvlqt.dylib` is checked with the macOS names.

`deploy-mac.sh` copies the Qt frameworks flat (`native/QtCore`, no `.framework` folders, no symlinks), rewrites every
load command to `@rpath/<name>` (Qt's FFmpeg libraries use `@loader_path/<name>`), thins the binaries to arm64, gives
each one a single `@loader_path` LC_RPATH and signs it ad hoc. `--clean` removes a previous deploy first.

## Tests on macOS

- **Unit tests** (`dotnet test src/VL.Qt.Tests`) run as on the other platforms, the native-backed ones against
  `runtimes/osx-arm64/native`.
- **SmokeTest**: `tools/test-mac.sh` runs it through its own executable, `VL.Qt.SmokeTest --nunit` (NUnitLite), so Qt
  lives on the main thread of the process and NUnit runs on another thread (`QtHost.RunTestsWithQtOnMainThread`).
  `dotnet test` cannot do that: its test host calls Qt from a worker thread, where AppKit refuses windows. The default
  platform is cocoa: the test windows open on the desktop for a moment, so the Mac needs a logged-in session.
- **Helper mode** (`QT_QPA_PLATFORM=cocoa dotnet VL.Qt.SmokeTest.dll --scenario reference-scenes`) runs the scenarios
  of `Framework/OwnProcess.cs` on the main thread, as on the other platforms.
- **Pixel compares** against the references run on WARP (Windows only) and are SKIP on the Mac.

## Known problems

| Problem | Cause | Workaround |
|---|---|---|
| The SmokeTest on Qt's offscreen platform crashes in the first grab (`QRhi::beginFrame`, Metal) | the offscreen platform has no Metal swap chain | cocoa (the default of `test-mac.sh`) |
| `qmlimportscanner` prints `deploy.qml:7: Expected token 'numeric literal'` | `qml/deploy.qml` has imports and no root object | none needed: the scan result is complete |
| A test window that another one covers completely gets no frames | macOS does not render an occluded window | open the windows of one scenario side by side (`PumpTest`) |

Writing scenarios that also hold on a Mac: the Retina screen runs them at a device pixel ratio of 2, so pixel checks
read the grab in device pixels (`Pixels.Px` scales), and lengths that count in pixels (pyramid steps, line widths)
need the ratio. Font metrics differ from Windows: a check that needs text to wrap or overflow uses a width with room
to spare. `QT_SCALE_FACTOR=0.5` runs a scenario at ratio 1 on a Retina Mac, which tells a test assumption from a
rendering problem.

## Lessons from VL.Skia.Renderer.CrossPlatform

The Skia renderer runs on macOS in vvvv exports already; what it had to solve, and where VL.Qt stands:

| Topic | Skia port | VL.Qt |
|---|---|---|
| Main thread | AppKit on the export's main thread, pumped per frame | the same: QtNative starts Qt on vvvv's main thread, `vlqt_app_process_events_for` pumps it |
| Live resize, moving a window, menus | AppKit runs its own loop until the mouse is released; frames keep running through a CFRunLoop timer in the common modes (`ModalLoop.cs`) | open: frames probably stall while a window is dragged; check on a Mac, then port the approach |
| Cmd+Q | app delegate cancels `terminate:` and lets go of VL's keep-alives (`AppQuit.cs`) | open: Qt's own menu has Quit; it must reach `ExportedApp.Exit` (same keep-alive release) |
| Export packaging | `setup.sh`, `Start <App>.command`, zip with Unix modes | ported (`VL.Qt.MacStart.targets`) |
| Retina | backing scale factor as VL's DIP factor | Qt scales windows by the device pixel ratio itself; the SmokeTest passes at ratio 2 |
| Fonts | Windows fonts are missing; ship font files with the export | the same; Qt's default font on macOS is the system font |
