#!/bin/sh
# Vigila la inactividad con quantum-helper; si no está (127) o el compositor no tiene el
# protocolo (3), con el proceso de Quickshell de tools/idle.
repo="$(dirname "$(dirname "$(readlink -f "$0")")")"
# quantumd ya vigila la inactividad (tema «guard»); al iniciar sesión tarda un momento en estar
for _ in 1 2 3 4 5; do
    "$repo/scripts/rust-run.sh" quantumctl call guard status 2>&1 | grep -q 'no existe el método' && exit 0
    sleep 1
done
"$repo/scripts/rust-run.sh" quantum-helper idle
rc=$?
case "$rc" in
    127) ;;
    3) logger -t quantum -p user.warning "quantum-helper idle: el compositor no tiene ext-idle-notify; se usa tools/idle" ;;
    *) exit "$rc" ;;
esac
exec qs -p "$repo/tools/idle/shell.qml" -n -d
