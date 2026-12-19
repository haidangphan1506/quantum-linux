#!/bin/sh
# Cho phép user vpsdash đọc giờ hết hạn chặn của fail2ban (chỉ đọc, không cần mật khẩu).
# Chạy TRÊN VPS, bằng sudo:
#   sudo sh f2b-expiry-sudo.sh [user]      (mặc định: user đã gọi sudo)
# Ghi file riêng /etc/sudoers.d/quantum-vps-f2b (không đụng file quantum-vps cũ),
# kiểm tra bằng visudo trước khi bật, rồi thử lệnh.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Cần chạy bằng sudo." >&2
  exit 1
fi

U="${1:-${SUDO_USER:-}}"
if [ -z "$U" ] || [ "$U" = root ]; then
  echo "Dùng: sudo sh $0 <user-vpsdash>" >&2
  exit 1
fi
if ! id "$U" >/dev/null 2>&1; then
  echo "User '$U' không tồn tại." >&2
  exit 1
fi

F2B="$(command -v fail2ban-client || true)"
if [ -z "$F2B" ]; then
  echo "Không tìm thấy fail2ban-client trên máy này." >&2
  exit 1
fi
# Đường dẫn tuyệt đối (sudoers so khớp theo đường dẫn thật)
F2B="$(readlink -f "$F2B")"

TARGET=/etc/sudoers.d/quantum-vps-f2b
TMP="$(mktemp /etc/sudoers.d/.quantum-vps-f2b.XXXXXX)"
trap 'rm -f "$TMP"' EXIT

cat > "$TMP" <<EOF
# vpsdash: đọc giờ hết hạn chặn của fail2ban (chỉ đọc)
$U ALL=(root) NOPASSWD: $F2B get * banip --with-time
EOF

chmod 0440 "$TMP"
if ! visudo -cf "$TMP" >/dev/null; then
  echo "Nội dung sudoers không hợp lệ, không ghi gì cả." >&2
  exit 1
fi
mv -f "$TMP" "$TARGET"
trap - EXIT

echo "Đã ghi $TARGET:"
cat "$TARGET"

echo
echo "Thử (không hỏi mật khẩu):"
if su -s /bin/sh -c "sudo -n $F2B get sshd banip --with-time" "$U" 2>/dev/null; then
  echo "OK: user $U đọc được giờ hết hạn."
else
  echo "Chưa chạy được. Kiểm tra: sudo -l -U $U" >&2
  exit 1
fi
