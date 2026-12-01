#!/usr/bin/env bash
# Builds and runs the macOS tests in one go (counterpart of tools/test-linux.sh): QtNative + Qt bundle, SmokeTest,
# dotnet test (VL.Qt.Tests). Works with the bash 3.2 of macOS.
# Usage: tools/test-mac.sh [--rid osx-arm64] [--qt-dir <dir>] [--platform offscreen|cocoa] [--skip-native]
#                          [--no-smoke] [--no-unit] [--out <dir>] [--only <scenario,...>] [-- <extra args for dotnet test>]
# The SmokeTest runs through its own executable with Qt on the main thread (`VL.Qt.SmokeTest --nunit`, NUnitLite):
# AppKit opens windows only there, and `dotnet test` calls Qt from a worker thread. Default platform cocoa: the test
# windows open on the desktop for a moment (needs a logged-in session). offscreen has no Metal swap chain yet (the
# first grab crashes). --only a,b = only the scenario categories a and b (as in test-linux.sh).
# Output: build/test-mac-<rid>/<platform>/ (smoke.out, smoke/smoke.xml, unit.out, unit.trx).
# Timing limits only warn (VLQT_PERF_WARN_ONLY=1 unless set). Exit 0 = everything green.
set -euo pipefail

RID='osx-arm64'
QT_ARGS=()
PLATFORM='cocoa'
SKIP_NATIVE=0
SMOKE=1
UNIT=1
OUT=''
ONLY=''
SMOKE_ARGS=()
export VLQT_PERF_WARN_ONLY="${VLQT_PERF_WARN_ONLY:-1}"
while [ $# -gt 0 ]; do
    case "$1" in
        --rid) RID="$2"; shift 2 ;;
        --qt-dir) QT_ARGS=(--qt-dir "$2"); shift 2 ;;
        --platform) PLATFORM="$2"; shift 2 ;;
        --skip-native) SKIP_NATIVE=1; shift ;;
        --no-smoke) SMOKE=0; shift ;;
        --no-unit) UNIT=0; shift ;;
        --out) OUT="$2"; shift 2 ;;
        --only) ONLY="$2"; shift 2 ;;
        --) shift; SMOKE_ARGS=("$@"); break ;;
        -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
case "$RID" in osx-arm64) ;; *) echo "unsupported rid: $RID" >&2; exit 2 ;; esac
case "$PLATFORM" in offscreen|cocoa) ;; *) echo "unsupported platform: $PLATFORM (offscreen, cocoa)" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ART="$ROOT/build/dotnet-$RID"
[ -n "$OUT" ] || OUT="$ROOT/build/test-mac-$RID/$PLATFORM"
mkdir -p "$OUT"
# Absolute: the SmokeTest runs from its bin folder and would resolve a relative --out there.
OUT="$(cd "$OUT" && pwd)"
step() { echo; echo "== $1"; }
command -v dotnet >/dev/null || { echo "dotnet not found (install the .NET 10 SDK)" >&2; exit 1; }

if [ "$SKIP_NATIVE" = 0 ]; then
    step "QtNative + Qt bundle ($RID)"
    # ${QT_ARGS[@]+...}: an empty array is "unbound" under set -u in bash 3.2
    "$ROOT/tools/build-native.sh" --rid "$RID" ${QT_ARGS[@]+"${QT_ARGS[@]}"} > "$OUT/build-native.log" 2>&1 \
        || { tail -30 "$OUT/build-native.log" >&2; exit 1; }
    tail -1 "$OUT/build-native.log"
    "$ROOT/tools/deploy-mac.sh" --rid "$RID" ${QT_ARGS[@]+"${QT_ARGS[@]}"} > "$OUT/deploy-mac.log" 2>&1 \
        || { tail -30 "$OUT/deploy-mac.log" >&2; exit 1; }
    tail -1 "$OUT/deploy-mac.log"
fi
[ -f "$ROOT/runtimes/$RID/native/libvlqt.dylib" ] || { echo "runtimes/$RID/native/libvlqt.dylib missing (drop --skip-native)" >&2; exit 1; }

export QT_QPA_PLATFORM="$PLATFORM"
# Keep the display and the system awake until this script ends: macOS renders no frames into windows on a sleeping
# display (they count as occluded). Keyboard tests also need the test windows to keep the key focus: leave the Mac alone.
if [ "$PLATFORM" = cocoa ] && command -v caffeinate >/dev/null; then caffeinate -d -i -w $$ & fi
# Log the active scenegraph/RHI backend (Metal) and device.
export QSG_INFO="${QSG_INFO:-1}"
unset DYLD_LIBRARY_PATH DYLD_FRAMEWORK_PATH

fail=0
if [ "$SMOKE" = 1 ]; then
    step "SmokeTest ($RID, QT_QPA_PLATFORM=$PLATFORM)"
    dotnet build "$ROOT/src/VL.Qt.SmokeTest" -c Release -v q -nologo -p:RuntimeIdentifier="$RID" \
        --artifacts-path "$ART" > "$OUT/smoke-build.log" 2>&1 || { grep -E 'error|Error' "$OUT/smoke-build.log" | head -20 >&2; exit 1; }
    SMOKE_EXE="$(find "$ART/bin/VL.Qt.SmokeTest" -name VL.Qt.SmokeTest.dll -path '*release*' | head -1)"
    [ -n "$SMOKE_EXE" ] || { echo "SmokeTest build output not found under $ART/bin" >&2; exit 1; }
    SMOKE_DIR="$(dirname "$SMOKE_EXE")"
    TEST_ARGS=(--noheader --labels=Before "--result=$OUT/smoke/smoke.xml")
    if [ -n "$ONLY" ]; then
        filter=''
        for n in $(echo "$ONLY" | tr ',' ' '); do filter="${filter:+$filter || }cat == $n"; done
        TEST_ARGS+=(--where "$filter")
    fi
    rm -rf "$OUT/smoke"; mkdir -p "$OUT/smoke"
    export VLQT_SMOKE_SMOKEDIR="$OUT/smoke"
    set +e
    (cd "$SMOKE_DIR" && exec dotnet VL.Qt.SmokeTest.dll --nunit "${TEST_ARGS[@]}" ${SMOKE_ARGS[@]+"${SMOKE_ARGS[@]}"}) > "$OUT/smoke.out" 2>&1 &
    pid=$!
    # Watchdog (macOS has no timeout(1)): VLQT_SMOKE_TIMEOUT seconds in total.
    limit="${VLQT_SMOKE_TIMEOUT:-1200}"
    start=$SECONDS
    while kill -0 "$pid" 2>/dev/null; do
        if [ $((SECONDS - start)) -ge "$limit" ]; then
            echo "WARN SmokeTest stopped after $limit s" >&2
            pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null
            break
        fi
        sleep 2
    done
    wait "$pid"; rc=$?
    set -e
    grep -hE 'Overall result|Test Count|^(FAIL|WARN|DRIFT)' "$OUT/smoke.out" | head -30 || true
    grep -m1 -hE 'Creating QRhi with backend|Graphics API' "$OUT/smoke.out" "$OUT/smoke/smoke.log" 2>/dev/null | head -1 || true
    [ "$rc" = 0 ] || { echo "SmokeTest exit $rc (full log: $OUT/smoke.out, results: $OUT/smoke/smoke.xml)"; fail=1; }
fi

if [ "$UNIT" = 1 ]; then
    step "source rules (tools/check-source-rules.py)"
    python3 -I "$ROOT/tools/check-source-rules.py" --root "$ROOT" || { echo "source rules failed"; fail=1; }
    step "dotnet test VL.Qt.Tests"
    set +e
    dotnet test "$ROOT/src/VL.Qt.Tests" -c Release -nologo --artifacts-path "$ART" --logger "console;verbosity=normal" \
        --logger "trx;LogFileName=unit.trx" --results-directory "$OUT" > "$OUT/unit.out" 2>&1
    rc=$?
    set -e
    grep -E '^\s*(Failed |Passed!|Failed!|Skipped!)|error' "$OUT/unit.out" | head -30 || true
    grep -A6 -E '^\s+Failed ' "$OUT/unit.out" | head -40 || true
    [ "$rc" = 0 ] || { echo "dotnet test exit $rc (full log: $OUT/unit.out, TRX: $OUT/unit.trx)"; fail=1; }
fi

[ "$fail" = 0 ] && echo "MACOS TESTS OK ($RID, $PLATFORM)" || echo "MACOS TESTS FAILED ($RID, $PLATFORM)"
exit "$fail"
