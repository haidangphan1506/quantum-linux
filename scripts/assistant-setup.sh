#!/usr/bin/env bash
# Cài bộ nghe và đọc tiếng Việt cho trợ lý (chạy hoàn toàn trên máy, không cần GPU).
#   scripts/assistant-setup.sh            cài hoặc cài tiếp phần còn thiếu
# Đặt ở ~/.local/share/quantum/assistant: venv/ (sherpa-onnx) và models/.
# sherpa-onnx phải là 1.x: bản 2.x không còn đọc được giọng Piper tiếng Việt.
set -euo pipefail

DIR="${XDG_DATA_HOME:-$HOME/.local/share}/quantum/assistant"
REL="https://github.com/k2-fsa/sherpa-onnx/releases/download"
SHERPA="1.13.8"

c() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

for x in python3 curl tar bzip2 sha256sum; do
  command -v "$x" >/dev/null || die "Thiếu lệnh $x."
done
mkdir -p "$DIR/models"

# Python hệ thống đổi phiên bản (vd. 3.13 -> 3.14) thì venv cũ hỏng: tạo lại
if ! "$DIR/venv/bin/python" -c "import sherpa_onnx, numpy, sys; sys.exit(sherpa_onnx.__version__ != '$SHERPA')" 2>/dev/null; then
  c "Cài sherpa-onnx $SHERPA"
  python3 -m venv --clear "$DIR/venv"
  "$DIR/venv/bin/pip" install --quiet --disable-pip-version-check "sherpa-onnx==$SHERPA" numpy
fi

# get <đường dẫn trên trang phát hành> <sha256> <file có mặt nghĩa là đã xong>
get() {
  local file="${1##*/}" tmp
  [[ -e "$DIR/models/$3" ]] && return 0
  c "Tải $file"
  tmp="$(mktemp -d "$DIR/models/.tai.XXXXXX")"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT
  curl -fL --retry 3 --progress-bar -o "$tmp/$file" "$REL/$1"
  echo "$2  $tmp/$file" | sha256sum --check --quiet || die "$file sai mã kiểm tra, không dùng file này."
  if [[ "$file" == *.tar.bz2 ]]; then
    tar -xjf "$tmp/$file" -C "$tmp"
    rm -rf "${DIR:?}/models/${file%.tar.bz2}"
    mv "$tmp/${file%.tar.bz2}" "$DIR/models/"
  else
    mv "$tmp/$file" "$DIR/models/"
  fi
  rm -rf "$tmp"
  trap - EXIT
}

VAD=silero_vad.onnx
ASR=sherpa-onnx-zipformer-vi-int8-2025-04-20
TTS=vits-piper-vi_VN-vais1000-medium
get "asr-models/$VAD" 9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6 "$VAD"
get "asr-models/$ASR.tar.bz2" 48d0fdc9b3515eb9b00c4dfec2883207ee5ebe5c95b1959e7afce87fc3391938 "$ASR"
get "tts-models/$TTS.tar.bz2" fa1367710767d36ed5cf13b4a449e20c35ffd12791c2e47c2e64142bfa55551a "$TTS"

c "Xong. Bấm Super+D để nói chuyện với trợ lý."
