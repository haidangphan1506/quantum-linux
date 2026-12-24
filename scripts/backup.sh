#!/usr/bin/env bash
# Copia de seguridad tipo Time Machine: una carpeta por copia; lo que no cambió son
# enlaces duros a la copia anterior (rsync --link-dest), así cada una ocupa solo lo nuevo.
#   backup.sh <destino> [origen=$HOME]
# El destino debe existir ya (p. ej. un disco externo montado) y admitir enlaces duros (ext4, btrfs…).
set -euo pipefail

dest="${1:?uso: backup.sh <destino> [origen]}"
src="${2:-$HOME}"
[[ -d $dest ]] || { echo "El destino no existe (¿disco sin montar?): $dest" >&2; exit 2; }
dest="$(realpath "$dest")"
src="$(realpath "$src")"
[[ $dest != "$src" ]] || { echo "El destino no puede ser el origen" >&2; exit 2; }

base="$dest/quantum-backup/$(uname -n)"
mkdir -p "$base"
exec 9>"$base/.lock"
flock -n 9 || { echo "Ya hay una copia en marcha" >&2; exit 3; }

stamp="$(date +%Y-%m-%d_%H%M%S)"
tmp="$base/$stamp.partial"
last="$(find "$base" -mindepth 1 -maxdepth 1 -type d -name '20*' ! -name '*.partial' | sort | tail -1)"

args=(-a --exclude=/.cache/ --exclude=/.local/share/Trash/ --exclude=node_modules/)
[[ $dest/ == "$src"/* ]] && args+=(--exclude="/${dest#"$src"/}/")
[[ -n $last ]] && args+=(--link-dest="$last")

rc=0
rsync "${args[@]}" "$src/" "$tmp/" || rc=$?
# 24 = archivos que desaparecieron durante la copia: la copia sigue siendo válida
[[ $rc == 0 || $rc == 24 ]] || { echo "rsync falló ($rc)" >&2; exit "$rc"; }
mv -T "$tmp" "$base/$stamp"

state="${XDG_STATE_HOME:-$HOME/.local/state}/quantum"
mkdir -p "$state"
date +%s > "$state/backup-last"
echo "$base/$stamp"
