#!/usr/bin/env bash
# Bundles the Qt runtime next to libvlqt.dylib in runtimes/<rid>/native (macOS counterpart of tools/deploy-linux.sh).
# Usage: tools/deploy-mac.sh [--rid osx-arm64] [--qt-dir ~/Qt/6.12.0/macos] [--clean]
# Run after tools/build-native.sh. Copies selected plugins/, the qml/ modules imported by the .qml files under
# src/VL.Qt.Native/qml/ (qml/deploy.qml lists the ones no file imports) and the @rpath closure of Qt (frameworks, FFmpeg).
# Layout: flat. A framework binary lib/QtCore.framework/Versions/A/QtCore lands as native/QtCore and every load command
# that names it is rewritten to @rpath/QtCore. No .framework folders and no symlinks, so NuGet and vvvv's exporter, which
# copy plain files, keep the bundle intact. Universal binaries are thinned to the RID's architecture.
# Every Mach-O then gets exactly one LC_RPATH, @loader_path relative to native/, and an ad-hoc signature (codesign -s -),
# which Apple Silicon needs to load code whose load commands changed.
# Checks afterwards: no load command outside the bundle or the system, no LC_RPATH outside the bundle, valid signatures.
# Works with the bash 3.2 that ships with macOS.
set -euo pipefail

QT_VERSION='6.12.0'
RID='osx-arm64'
QT_DIR=''
CLEAN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --rid) RID="$2"; shift 2 ;;
        --qt-dir) QT_DIR="$2"; shift 2 ;;
        --clean) CLEAN=1; shift ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

case "$RID" in
    osx-arm64) ARCH='arm64' ;;
    *) echo "unsupported rid: $RID (supported: osx-arm64)" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -n "$QT_DIR" ] || QT_DIR="${VLQT_QT_ROOT:-$HOME/Qt}/$QT_VERSION/macos"
NATIVE="$ROOT/runtimes/$RID/native"
LIB="$NATIVE/libvlqt.dylib"

fail() { echo "$1" >&2; exit 1; }
[ -f "$QT_DIR/lib/QtCore.framework/QtCore" ] || fail "Qt not found in $QT_DIR (run tools/setup-qt.sh)"
[ -f "$LIB" ] || fail "$LIB missing (run tools/build-native.sh)"
for t in otool install_name_tool lipo codesign python3; do
    command -v "$t" >/dev/null || fail "$t not found (xcode-select --install)"
done

# Remove a previous deploy, keep QtNative and the shaders.
if [ "$CLEAN" = 1 ]; then
    rm -rf "$NATIVE/plugins" "$NATIVE/qml"
    find "$NATIVE" -maxdepth 1 -type f ! -name 'libvlqt.dylib' ! -name '*.dSYM' -delete
fi

copy() { mkdir -p "$(dirname "$2")"; cp -L "$1" "$2"; chmod 644 "$2"; }

# --- plugins: what VL.Qt can load on macOS. Left out on purpose (as on Linux and Windows): tls, networkinformation,
# generic, qmltooling, sqldrivers, printsupport, styles (Qt Widgets), designer, help, qmllint/qmlls, and the darwin
# multimedia backend (Video uses FFmpeg on every platform).
plugins="platforms/libqcocoa.dylib platforms/libqoffscreen.dylib platforms/libqminimal.dylib
imageformats/*.dylib iconengines/*.dylib multimedia/libffmpegmediaplugin.dylib"
for p in $plugins; do
    found=0
    for f in "$QT_DIR"/plugins/$p; do
        [ -f "$f" ] || continue
        found=1
        copy "$f" "$NATIVE/${f#"$QT_DIR"/}"
    done
    [ "$found" = 1 ] || echo "warning: plugin $p not in Qt, skipped" >&2
done

# --- qml: modules imported by the files under qml/ (qmlimportscanner resolves transitive imports). Only the files of each
# module folder itself; nested folders are separate modules. Same style rule as deploy-linux.sh (only Basic, #213).
modules="$("$QT_DIR/libexec/qmlimportscanner" -rootPath "$ROOT/src/VL.Qt.Native/qml" -importPath "$QT_DIR/qml" \
    | python3 -I -c 'import json,sys
for m in json.load(sys.stdin):
    if m.get("type") == "module" and m.get("relativePath"): print(m["relativePath"])')"
[ -n "$modules" ] || fail "qmlimportscanner found no QML modules"
skip_re='^QtQuick/(Controls/(Fusion|Imagine|Material|Universal|FluentWinUI3|Windows|macOS|iOS|Native)(/.*)?|NativeStyle|Layouts)$'
modules="$(printf '%s\n' $modules | grep -Ev "$skip_re" || true)"
for m in $modules; do
    mkdir -p "$NATIVE/qml/$m"
    find "$QT_DIR/qml/$m" -maxdepth 1 -type f -exec cp -L {} "$NATIVE/qml/$m/" \;
done
# Trim as trim-linux.sh does: tooling metadata and loose Controls sources (the plugins carry compiled copies).
find "$NATIVE/qml" -name 'plugins.qmltypes' -delete
find "$NATIVE/qml/QtQuick/Controls" -name '*.qml' -delete 2>/dev/null || true
# dSYM bundles of Qt are debug data only.
find "$NATIVE" -name '*.dSYM' -type d -prune -exec rm -rf {} +

machos() {
    find "$NATIVE" -type f \( -name '*.dylib' -o -perm -u+x \) | while read -r f; do
        file -b "$f" | grep -q 'Mach-O' && echo "$f"
    done
    # flat framework binaries have no extension and no executable bit after copy()
    find "$NATIVE" -maxdepth 1 -type f -name 'Qt*' ! -name '*.*'
}
# Load commands of a Mach-O (without its own id).
deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep -v "^$(otool -D "$1" | tail -n +2)\$" || true; }
# Flat name of an @rpath dependency: @rpath/QtCore.framework/Versions/A/QtCore -> QtCore, @rpath/libavcodec.61.dylib -> same.
flat() { case "$1" in *.framework/*) basename "$1" ;; *) echo "${1#@rpath/}" ;; esac; }

# --- libs: @rpath closure of everything in the bundle, resolved against Qt's lib/ (frameworks, FFmpeg).
while :; do
    added=0
    for dep in $(machos | sort -u | while read -r f; do deps "$f"; done | grep '^@rpath/' | sort -u); do
        name="$(flat "$dep")"
        [ -e "$NATIVE/$name" ] && continue
        src="$QT_DIR/lib/${dep#@rpath/}"
        [ -f "$src" ] || fail "$dep is needed but not in $QT_DIR/lib"
        copy "$src" "$NATIVE/$name"
        added=1
    done
    [ "$added" = 1 ] || break
done

# --- per Mach-O: thin, rewrite ids and load commands to the flat names, one @loader_path LC_RPATH, ad-hoc signature.
count=0
for f in $(machos | sort -u); do
    if [ "$(lipo -archs "$f" 2>/dev/null)" != "$ARCH" ]; then
        lipo "$f" -thin "$ARCH" -output "$f.thin" 2>/dev/null && mv "$f.thin" "$f" \
            || { rm -f "$f.thin"; lipo -archs "$f" | grep -qw "$ARCH" || fail "$f has no $ARCH slice"; }
    fi
    args=()
    rel="${f#"$NATIVE"/}"
    [ "$(dirname "$rel")" != . ] || args+=(-id "@rpath/$rel")
    for dep in $(deps "$f" | grep '^@rpath/.*\.framework/' || true); do
        args+=(-change "$dep" "@rpath/$(flat "$dep")")
    done
    depth="$(awk -F/ '{print NF-1}' <<<"$rel")"
    want='@loader_path'
    i=0; while [ "$i" -lt "$depth" ]; do want="$want/.."; i=$((i + 1)); done
    # install_name_tool refuses -delete_rpath and -add_rpath of the same path in one call: keep the wanted one if present
    # (libvlqt.dylib has it from the build, every file has it after an earlier run) and delete only the others.
    have=0
    for rp in $(otool -l "$f" | awk '/cmd LC_RPATH/ {getline; getline; print $2}'); do
        if [ "$rp" = "$want" ]; then have=1; else args+=(-delete_rpath "$rp"); fi
    done
    [ "$have" = 1 ] || args+=(-add_rpath "$want")
    # Qt's binaries are linked with header room for new load commands; a failure here names the file.
    [ "${#args[@]}" = 0 ] || install_name_tool "${args[@]}" "$f" || fail "install_name_tool failed: $rel"
    codesign --force --sign - "$f" >/dev/null 2>&1 || fail "codesign failed: $rel"
    count=$((count + 1))
done

# --- checks
bad=0
for f in $(machos | sort -u); do
    rel="${f#"$NATIVE"/}"
    for dep in $(deps "$f"); do
        case "$dep" in
            /System/*|/usr/lib/*) ;;
            @rpath/*) [ -f "$NATIVE/${dep#@rpath/}" ] || { echo "unresolved in $rel: $dep" >&2; bad=1; } ;;
            *) echo "load command outside the bundle in $rel: $dep" >&2; bad=1 ;;
        esac
    done
    for rp in $(otool -l "$f" | awk '/cmd LC_RPATH/ {getline; getline; print $2}'); do
        case "$rp" in @loader_path*) ;; *) echo "LC_RPATH outside the bundle in $rel: $rp" >&2; bad=1 ;; esac
    done
    codesign --verify "$f" 2>/dev/null || { echo "invalid signature: $rel" >&2; bad=1; }
done
# Licenses: GPL-only or commercial Qt modules must not be in the bundle (same list as check-licenses.sh).
denied="$(ls "$NATIVE" | grep -E '^Qt(Quick3D[A-Za-z]*|Charts[A-Za-z]*|DataVisualization[A-Za-z]*|Graphs[A-Za-z]*|QuickTimeline[A-Za-z]*|VirtualKeyboard[A-Za-z]*|Mqtt|Coap|Opcua[A-Za-z]*)$' || true)"
[ -z "$denied" ] || { echo "GPL-only or commercial Qt modules in the bundle:"$'\n'"$denied" >&2; bad=1; }
[ "$bad" = 0 ] || fail "deploy check failed"

size="$(du -sh "$NATIVE" | cut -f1)"
echo "Deployed Qt $QT_VERSION to $NATIVE ($count Mach-O files, $size)"
