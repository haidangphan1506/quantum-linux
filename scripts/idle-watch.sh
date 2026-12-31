#!/bin/sh
# Vigila la inactividad con quantum-helper; si no está (127) o el compositor no tiene el
# protocolo (3), con el proceso de Quickshell de tools/idle.
repo="$(dirname "$(dirname "$(readlink -f "$0")")")"
"$repo/scripts/rust-run.sh" quantum-helper idle
rc=$?
case "$rc" in
    127) ;;
    3) logger -t quantum -p user.warning "quantum-helper idle: el compositor no tiene ext-idle-notify; se usa tools/idle" ;;
    *) exit "$rc" ;;
esac
exec qs -p "$repo/tools/idle/shell.qml" -n -d
