#!/usr/bin/env bash
# Bloquea la pantalla ANTES de suspender: mantiene un inhibidor «delay» de logind,
# espera la señal PrepareForSleep, bloquea y suelta el inhibidor para que suspenda.
# Lo arranca services/Power.qml (y lo mata al desactivar la opción o recargar).
set -u

QS_CONFIG="${QS_CONFIG:-caelestia}"
inhibitor=""
# Quickshell puede matar este script sin que corran los trap: cada hijo recibe
# SIGTERM del kernel al morir su padre, para no dejar procesos huérfanos.
tie=(setpriv --pdeathsig TERM)
release() { if [[ -n $inhibitor ]]; then kill "$inhibitor" 2>/dev/null; inhibitor=""; fi; }
take() {
  release
  "${tie[@]}" systemd-inhibit --what=sleep --mode=delay --who="Quantum Shell" \
    --why="Bloquear la pantalla antes de suspender" "${tie[@]}" sleep infinity &
  inhibitor=$!
}

exec 3< <(exec "${tie[@]}" gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1)
monitor=$!
trap 'release; kill "$monitor" 2>/dev/null' EXIT
trap 'exit 0' TERM INT HUP

take
while read -r line <&3; do
  case $line in
    *"PrepareForSleep (true,)"*)
      qs -c "$QS_CONFIG" ipc call lock lock >/dev/null 2>&1
      sleep 0.8   # que la superficie de bloqueo llegue a dibujarse
      release ;;
    *"PrepareForSleep (false,)"*) take ;;
  esac
done
