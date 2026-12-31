#!/bin/sh
# Vigila la inactividad: el binario de rust/ si está compilado; si no (o si el compositor
# no tiene el protocolo), el proceso de Quickshell de tools/idle.
repo="$(dirname "$(dirname "$(readlink -f "$0")")")"
bin="$repo/rust/target/release/quantum-helper"
if [ -x "$bin" ]; then
    "$bin" idle
    rc=$?
    [ "$rc" = 3 ] || exit "$rc"
fi
exec qs -p "$repo/tools/idle/shell.qml" -n -d
