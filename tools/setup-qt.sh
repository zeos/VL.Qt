#!/usr/bin/env bash
# Installs the pinned Qt version via aqtinstall (LGPL modules only): base + Qt Multimedia (Video element, FFmpeg backend).
# Linux and macOS counterpart of tools/setup-qt.ps1 (same Qt version and modules).
# Usage: tools/setup-qt.sh [--rid linux-x64|linux-arm64|osx-arm64] [--out-dir ~/Qt]   (default out dir: $VLQT_QT_ROOT or ~/Qt)
# aqtinstall runs from a private venv (${XDG_CACHE_HOME:-~/.cache}/vlqt/aqt-venv), so no system pip is needed.
set -euo pipefail

QT_VERSION='6.12.0'
# Default RID from the host (x86_64 -> linux-x64, aarch64 -> linux-arm64; macOS -> osx-arm64).
case "$(uname -s)/$(uname -m)" in Darwin/*) RID='osx-arm64' ;; */aarch64|*/arm64) RID='linux-arm64' ;; *) RID='linux-x64' ;; esac
OUT_DIR="${VLQT_QT_ROOT:-$HOME/Qt}"
while [ $# -gt 0 ]; do
    case "$1" in
        --rid) RID="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

case "$RID" in
    linux-x64) QT_HOST='linux'; QT_ARCH='linux_gcc_64'; QT_SUB='gcc_64' ;;
    linux-arm64) QT_HOST='linux_arm64'; QT_ARCH='linux_gcc_arm64'; QT_SUB='gcc_arm64' ;;
    # macOS: one universal (arm64 + x86_64) install; build-native.sh picks the architecture.
    osx-arm64) QT_HOST='mac'; QT_ARCH='clang_64'; QT_SUB='macos' ;;
    *) echo "unsupported rid: $RID (supported: linux-x64, linux-arm64, osx-arm64)" >&2; exit 2 ;;
esac
# Shared library suffix and the Qt Multimedia library: frameworks on macOS (lib/QtMultimedia.framework).
case "$RID" in
    osx-*) EXT='dylib'; MM_LIB='QtMultimedia.framework/QtMultimedia' ;;
    *) EXT='so'; MM_LIB='libQt6Multimedia.so*' ;;
esac

QT_DIR="$OUT_DIR/$QT_VERSION/$QT_SUB"

# qsb (qtshadertools) bakes the ShaderEffect shaders at build time (#437), never shipped.
has_qsb() { [ -x "$QT_DIR/bin/qsb" ] || [ -x "$QT_DIR/libexec/qsb" ]; }
has_base() { { [ -x "$QT_DIR/bin/qtpaths6" ] || [ -x "$QT_DIR/bin/qtpaths" ]; } && has_qsb; }
# Qt Multimedia ships the FFmpeg libraries (libavcodec.so.* / libavcodec.*.dylib, ...) in lib/ next to Qt Multimedia.
has_multimedia() {
    compgen -G "$QT_DIR/lib/$MM_LIB" >/dev/null &&
        [ -f "$QT_DIR/plugins/multimedia/libffmpegmediaplugin.$EXT" ] &&
        compgen -G "$QT_DIR/lib/libavcodec*.$EXT*" >/dev/null
}

if has_base && has_multimedia; then
    echo "Qt $QT_VERSION ($RID) already present: $QT_DIR"
else
    venv="${XDG_CACHE_HOME:-$HOME/.cache}/vlqt/aqt-venv"
    if [ ! -x "$venv/bin/python" ]; then
        mkdir -p "$(dirname "$venv")"
        # Ubuntu ships python3 without ensurepip unless python3-venv is installed; bootstrap pip directly then.
        if ! python3 -m venv "$venv" 2>/dev/null; then
            rm -rf "$venv"
            python3 -m venv --without-pip "$venv"
            curl -fsSL https://bootstrap.pypa.io/get-pip.py | "$venv/bin/python" - --quiet
        fi
    fi
    "$venv/bin/python" -m pip install --quiet --upgrade aqtinstall
    # Base install contains qtbase, qtdeclarative (QtQuick, QtQuick.Shapes, qml tool) and qtshadertools;
    # -m adds Qt Multimedia.
    "$venv/bin/python" -m aqt install-qt "$QT_HOST" desktop "$QT_VERSION" "$QT_ARCH" -O "$OUT_DIR" -m qtmultimedia qtshadertools
fi

fail() { echo "$1" >&2; exit 1; }
qtpaths="$QT_DIR/bin/qtpaths6"; [ -x "$qtpaths" ] || qtpaths="$QT_DIR/bin/qtpaths"
v="$("$qtpaths" --qt-version)"
[ "$v" = "$QT_VERSION" ] || fail "qtpaths reports $v, expected $QT_VERSION"
[ -d "$QT_DIR/qml/QtQuick/Shapes" ] || fail 'QtQuick.Shapes missing'
[ -f "$QT_DIR/qml/QtMultimedia/qmldir" ] || fail 'QtMultimedia missing'
[ -f "$QT_DIR/plugins/multimedia/libffmpegmediaplugin.$EXT" ] || fail 'Qt Multimedia FFmpeg plugin missing'
compgen -G "$QT_DIR/lib/libavcodec*.$EXT*" >/dev/null || fail "FFmpeg libraries (libavcodec*.$EXT) missing in lib"
has_qsb || fail 'qsb missing (qtshadertools)'
# macOS builds the qml tool as an app bundle (bin/qml.app).
[ -x "$QT_DIR/bin/qml" ] || [ -d "$QT_DIR/bin/qml.app" ] || fail 'qml tool missing (qtdeclarative)'
echo "Qt $v OK: $QT_DIR"
