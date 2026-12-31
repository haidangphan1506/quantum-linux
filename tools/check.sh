#!/usr/bin/env bash
# Kiểm tra trước khi đẩy code; CI (.github/workflows/ci.yml) chạy đúng script này.
#   tools/check.sh          tất cả
#   tools/check.sh rust     fmt, clippy, test
#   tools/check.sh qml      cú pháp của mọi file .qml
set -euo pipefail
cd "$(dirname "$(dirname "$(readlink -f "$0")")")"

rust() (
  cd rust
  cargo fmt --all --check
  cargo clippy --workspace --all-targets --locked -- -D warnings
  cargo test --workspace --locked
)

qml() {
  local lint=/usr/lib/qt6/bin/qmllint
  [[ -x "$lint" ]] || { echo "Thiếu $lint (gói qt6-declarative)" >&2; return 1; }
  # Chỉ bắt lỗi cú pháp: qmllint không biết các kiểu của Quickshell và qs.* nên cảnh báo về kiểu là
  # nhiễu. duplicate-ids báo nhầm khi hai delegate khác nhau dùng chung tên id.
  git ls-files -z --cached --others --exclude-standard '*.qml' | xargs -0 -P"$(nproc)" -I{} sh -c '
    [ -e "$2" ] || exit 0
    out="$("$1" --syntax.duplicate-ids disable "$2" 2>&1)" && exit 0
    printf "LỖI %s\n%s\n" "$2" "$(printf "%s\n" "$out" | grep -A2 "\[syntax\]\|^Error\|Failed" || printf "%s\n" "$out")"
    exit 1' sh "$lint" {}
  echo "QML: cú pháp đúng"
}

case "${1:-all}" in
  rust) rust ;;
  qml) qml ;;
  all) qml; rust ;;
  *) echo "Dùng: tools/check.sh [rust|qml]" >&2; exit 2 ;;
esac
