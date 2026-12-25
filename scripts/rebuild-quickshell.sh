#!/usr/bin/env bash
# Build lại quickshell theo Qt đang cài (khi log báo «Quickshell was built against Qt x
# but the system has updated to Qt y»). Dùng PKGBUILD chính thức của Arch, thêm «.1» vào
# pkgrel để bản build lại mới hơn bản đang cài; bản chính thức kế tiếp vẫn ghi đè được.
#   rebuild-quickshell.sh           build rồi cài (hỏi mật khẩu sudo)
#   rebuild-quickshell.sh --check   chỉ tải PKGBUILD + mã nguồn và kiểm checksum
set -euo pipefail

check=0
case ${1:-} in
  --check) check=1 ;;
  "") ;;
  *) echo "Cách dùng: $0 [--check]" >&2; exit 2 ;;
esac

die() { echo "Lỗi: $*" >&2; exit 1; }
[[ $EUID -ne 0 ]] || die "đừng chạy bằng sudo/root (makepkg từ chối); script tự gọi sudo khi cần."
for c in git makepkg pacman; do command -v "$c" >/dev/null || die "thiếu lệnh $c (cài base-devel và git)."; done

# Không build trên hệ thống nâng cấp dở: Qt mới trong kho thì -Syu trước, rồi build theo Qt đó
if command -v checkupdates >/dev/null; then
  pending=$(checkupdates 2>/dev/null | grep -E '^(qt6-|quickshell )' || true)
  if [[ -n $pending ]]; then
    printf '%s\n' "$pending"
    die "có bản cập nhật Qt/quickshell đang chờ. Chạy «sudo pacman -Syu» trước (có thể không cần build nữa)."
  fi
fi

echo "Qt đang cài : $(pacman -Q qt6-base | cut -d' ' -f2)"
echo "quickshell  : $(pacman -Q quickshell | cut -d' ' -f2)"

mkdir -p "${XDG_CACHE_HOME:-$HOME/.cache}"
dir=$(mktemp -d "${XDG_CACHE_HOME:-$HOME/.cache}/quickshell-rebuild.XXXXXX")
trap 'echo "Giữ lại thư mục build để xem lỗi: $dir" >&2' ERR
git clone --quiet --depth 1 https://gitlab.archlinux.org/archlinux/packaging/packages/quickshell.git "$dir/pkg"
cd "$dir/pkg"
sed -i -E 's/^pkgrel=([0-9]+)$/pkgrel=\1.1/' PKGBUILD
grep -qE '^pkgrel=[0-9]+\.1$' PKGBUILD || die "không sửa được pkgrel trong PKGBUILD (xem $dir/pkg/PKGBUILD)."

# 0.3.2: máy chủ nay sinh tệp .tar.gz khác bản Arch đã tính checksum (nội dung vẫn đúng tag).
# Lấy bằng git, ghim đúng commit của tag v0.3.2: mã commit tự bảo đảm toàn vẹn.
# Dùng mirror GitHub vì máy chủ gốc hay ngắt giữa chừng khi clone.
if grep -qx 'pkgver=0.3.2' PKGBUILD; then
  cat >>PKGBUILD <<'EOF'

source=("$pkgname::git+https://github.com/quickshell-mirror/quickshell.git#commit=4f508be500dea6e5732cc3d50382a0048b17e7b1")
sha256sums=('SKIP')
makedepends+=(git)
EOF
fi

if ((check)); then
  makepkg --verifysource --nodeps
  echo "Ổn: PKGBUILD và mã nguồn đã tải (đúng commit đã ghim). Chưa build, chưa cài gì."
else
  # -s cài gói cần để build, -i cài gói vừa build, -r gỡ lại các gói chỉ dùng để build
  makepkg -sir
fi

cd / && rm -rf -- "$dir"
((check)) || cat <<'EOF'

Đã cài. Khởi động lại shell để dùng bản mới (đừng làm khi màn hình đang khoá):
  qs kill -c caelestia; qs -c caelestia -n -d
Kiểm tra không còn cảnh báo Qt:
  qs log -c caelestia | grep 'built against'
EOF
