#!/usr/bin/env bash
# Trims runtimes/<rid>/native after tools/deploy-mac.sh: removes Qt parts VL.Qt never loads (macOS counterpart of
# trim-linux.sh and trim-deploy.ps1). Idempotent. Called by deploy-mac.sh; run order: build-native.sh -> deploy-mac.sh
# (deploy + trim + check-licenses.sh) -> tests. Works with the bash 3.2 of macOS.
# Usage: tools/trim-mac.sh [--rid osx-arm64 | --path <native dir>] [--dry-run]
set -euo pipefail

RID='osx-arm64'
NATIVE=''
DRY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --rid) RID="$2"; shift 2 ;;
        --path) NATIVE="$2"; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -n "$NATIVE" ] || NATIVE="$ROOT/runtimes/$RID/native"
[ -d "$NATIVE" ] || { echo "$NATIVE missing (run tools/deploy-mac.sh)" >&2; exit 1; }
NATIVE="$(cd "$NATIVE" && pwd)"

# Each entry: path relative to native/ (glob allowed) | reason. Same reasons as trim-linux.sh.
remove=(
    'qml/*/plugins.qmltypes|Type metadata for tooling (qmllint/qmlls); the engine loads types from the plugin libraries.'
    'qml/*/*/plugins.qmltypes|same as above, nested modules.'
    'qml/*/*/*/plugins.qmltypes|same as above, nested modules (QtQuick/Controls/Basic, ...).'
    'qml/*/*/*/*/plugins.qmltypes|same as above, nested modules (QtQuick/Controls/Basic/impl).'
    'qml/QtQuick/Controls/*.qml|Loose QML sources; qmldir `prefer :/qt-project.org/...` loads the copies compiled into the plugin libraries (#213).'
    'qml/QtQuick/Controls/*/*.qml|same as above (Basic, impl).'
    'qml/QtQuick/Controls/*/*/*.qml|same as above (Basic/impl).'
    '*.dSYM|Debug symbols of Qt, not loaded at run time.'
    'plugins/*/*.dSYM|same as above, plugins.'
)
# Qt Quick Controls styles other than Basic (#213): deploy-mac.sh already skips them; safety net for older deploys.
for style in Fusion Imagine Material Universal FluentWinUI3 Windows Native macOS iOS; do
    remove+=("qml/QtQuick/Controls/$style|Controls style $style: not used, only Basic is (#213).")
    remove+=("QtQuickControls2$style*|Controls style $style libraries (only loaded by its style plugin).")
done
remove+=('qml/QtQuick/NativeStyle|Native style base, not used (#213).' 'QtQuickNativeStyle|Only loaded by the native styles.')
remove+=('qml/QtQuick/Layouts|QtQuick.Layouts: only imported by the removed styles.' 'QtQuickLayouts|Only loaded by the Layouts plugin and the removed styles.')

mb() { du -sk "$1" | awk '{printf "%.1f", $1 / 1024}'; }
before="$(mb "$NATIVE")"
count=0
for e in "${remove[@]}"; do
    pat="${e%%|*}"; why="${e#*|}"
    # shellcheck disable=SC2086 # glob on purpose
    for f in "$NATIVE"/$pat; do
        [ -e "$f" ] || continue
        count=$((count + 1))
        if [ "$DRY" = 1 ]; then echo "would remove  ${f#"$NATIVE"/}  ($why)"; else rm -rf "$f"; echo "removed  ${f#"$NATIVE"/}"; fi
    done
done
[ "$DRY" = 1 ] || find "$NATIVE" -mindepth 1 -type d -empty -delete
echo "Trimmed $NATIVE : $count item(s), $before MB -> $(mb "$NATIVE") MB"
