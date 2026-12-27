#!/usr/bin/env bash
# Cài lại quantum-vps-helper lên máy từ xa. Chạy ở máy local:  scripts/reinstall-helper.sh [host]
# Chỉ thay file helper, không đụng tới sudoers. Sẽ hỏi mật khẩu sudo một lần.
set -euo pipefail

HOST="${1:-vps}"
SRC="$(dirname "$(readlink -f "$0")")/../quantum-vps-helper"
DST=/usr/local/bin/quantum-vps-helper
SUM="$(sha256sum < "$SRC" | cut -d' ' -f1)"

TMP="$(ssh "$HOST" mktemp)"
trap 'ssh "$HOST" rm -f "$TMP"' EXIT
scp -q "$SRC" "$HOST:$TMP"

# Chép vào file tạm thuộc root, kiểm sha256, giữ bản cũ (.bak) rồi mới thay.
ssh -t "$HOST" "sudo sh -c 'set -e
  install -o root -g root -m 755 $TMP $DST.new
  echo \"$SUM  $DST.new\" | sha256sum -c -
  if [ -f $DST ]; then cp -p $DST $DST.bak; fi
  mv -f $DST.new $DST'"

echo "--- Kiểm tra (số lần bị ban đọc qua helper):"
ssh "$HOST" "sudo -n $DST fail2ban-db bancounts" |
  python3 -c 'import json,sys; d=json.load(sys.stdin); print("103.149.28.114:", d.get("sshd",{}).get("103.149.28.114"))'
