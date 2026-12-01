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
- **SmokeTest under `dotnet test`** does not run yet: the test host calls Qt from a worker thread, where AppKit refuses
  windows, and Qt's offscreen platform has no Metal swap chain (the first window grab crashes in `QRhi::beginFrame`).
- **SmokeTest helper mode** starts Qt on the main thread with the cocoa platform, as an exported app does:
  `QT_QPA_PLATFORM=cocoa dotnet VL.Qt.SmokeTest.dll --scenario reference-scenes` in the SmokeTest output folder. Only the
  scenarios listed in `Framework/OwnProcess.cs` run there.

## Known problems

| Problem | Cause | Workaround |
|---|---|---|
| `dotnet test` of the SmokeTest crashes in the first grab | offscreen platform without a Metal swap chain; cocoa needs the main thread | helper mode with cocoa (above); a main-thread runner for all scenarios is open |
| `qmlimportscanner` prints `deploy.qml:7: Expected token 'numeric literal'` | `qml/deploy.qml` has imports and no root object | none needed: the scan result is complete |
