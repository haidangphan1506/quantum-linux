#!/usr/bin/env bash
# Texto en vivo: selecciona una zona, reconoce el texto (tesseract) y lo copia.
set -uo pipefail
notify() { notify-send -a Quantum "$@"; }

command -v tesseract >/dev/null || { notify "OCR" "tesseract chưa được cài (tesseract, tesseract-data-vie/eng)"; exit 1; }
geom=$(slurp -b 00000066 -c ffffffff -w 2) || exit 0      # Esc = huỷ

langs=$(tesseract --list-langs 2>/dev/null | grep -xE 'vie|eng' | paste -sd+ -)
text=$(grim -g "$geom" - | tesseract stdin stdout -l "${langs:-eng}" 2>/dev/null)
if [[ -z ${text//[[:space:]]/} ]]; then
  notify "OCR" "Không nhận được chữ nào trong vùng chọn"
  exit 1
fi
printf '%s' "$text" | wl-copy
notify "Đã chép chữ" "${text:0:200}"
