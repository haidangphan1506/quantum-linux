#!/usr/bin/env bash
# Operaciones de archivos del escritorio. Nunca sobrescribe: si el nombre existe,
# se añade un número. Las rutas llegan como argumentos (nunca se interpretan).
#   desktop-files.sh newfolder <carpeta> <nombre>      → imprime la ruta creada
#   desktop-files.sh rename <ruta> <nombre nuevo>      → imprime la ruta nueva
#   desktop-files.sh copy|move <carpeta> <ruta>...     → copia o mueve dentro de la carpeta
set -euo pipefail

free_name() { # free_name <carpeta> <nombre>
  local dir="$1" name="$2" base ext="" n=2
  base="$name"
  if [[ $name == ?*.* && ! -d $dir/$name ]]; then base="${name%.*}"; ext=".${name##*.}"; fi
  local out="$dir/$name"
  while [[ -e $out || -L $out ]]; do out="$dir/$base $n$ext"; n=$((n + 1)); done
  printf '%s' "$out"
}
valid_name() { [[ -n $1 && $1 != . && $1 != .. && $1 != */* ]] || { echo "Nombre no válido: $1" >&2; exit 2; }; }

cmd="${1:?}"; shift
case $cmd in
  newfolder)
    valid_name "$2"
    out="$(free_name "$1" "$2")"
    mkdir -- "$out"
    printf '%s\n' "$out" ;;
  rename)
    valid_name "$2"
    src="$1"; dir="$(dirname -- "$src")"
    [[ $2 != "$(basename -- "$src")" ]] || exit 0
    [[ ! -e $dir/$2 && ! -L $dir/$2 ]] || { echo "Ya existe: $2" >&2; exit 3; }
    mv -n -- "$src" "$dir/$2"
    printf '%s\n' "$dir/$2" ;;
  copy|move)
    dir="$1"; shift
    [[ -d $dir ]] || { echo "No es una carpeta: $dir" >&2; exit 2; }
    real_dir="$(realpath -- "$dir")"
    for src in "$@"; do
      [[ -e $src || -L $src ]] || continue
      # una carpeta no puede meterse dentro de sí misma
      if [[ -d $src && ! -L $src ]]; then
        case "$real_dir/" in "$(realpath -- "$src")"/*) echo "No se puede: $src dentro de sí misma" >&2; continue ;; esac
      fi
      # mover al mismo sitio no hace nada
      [[ $cmd == move && "$(realpath -- "$(dirname -- "$src")")" == "$real_dir" ]] && continue
      out="$(free_name "$dir" "$(basename -- "$src")")"
      if [[ $cmd == copy ]]; then cp -a -- "$src" "$out"; else mv -n -- "$src" "$out"; fi
    done ;;
  *) echo "Orden desconocida: $cmd" >&2; exit 2 ;;
esac
