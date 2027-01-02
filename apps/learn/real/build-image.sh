#!/bin/sh
# Dựng image máy Ubuntu của sự cố: run → cài gói → commit. QL_BASE=<image cũ> để cài thêm trên nền có sẵn cho nhanh.
set -e
cd "$(dirname "$0")"
IMG=quantum-learn:vps2   # đổi số khi thêm gói, để máy đang có image cũ tự dựng lại (realterm.mjs dùng cùng tên)
docker rm -f ql-build ql-build-cli >/dev/null 2>&1 || true
docker run -d --name ql-build "${QL_BASE:-ubuntu:24.04}" sleep 3600 >/dev/null
docker exec -e DEBIAN_FRONTEND=noninteractive ql-build bash -c '
  apt-get update -qq && apt-get install -y -qq --no-install-recommends \
    sudo procps psmisc iproute2 iputils-ping net-tools dnsutils curl wget ca-certificates \
    vim-tiny nano less file tree htop lsof strace cron openssh-client rsync git jq \
    unzip zip tar gzip xz-utils bzip2 man-db python3 nginx-light logrotate bc \
    systemd systemd-sysv dbus openssh-server nodejs \
    ufw iptables fail2ban wireguard-tools netcat-openbsd nmap plocate openssl acl >/dev/null &&
  systemctl mask getty.target console-getty.service systemd-logind.service systemd-networkd.service systemd-resolved.service apt-daily.timer apt-daily-upgrade.timer motd-news.timer >/dev/null 2>&1 || true &&
  systemctl disable nginx ssh ufw fail2ban plocate-updatedb.timer >/dev/null 2>&1 || true &&
  rm -rf /var/lib/apt/lists/* &&
  echo "%sudo ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/ql && chmod 440 /etc/sudoers.d/ql &&
  mkdir -p /opt/ql'
# Docker riêng của lab (engine + CLI + compose + buildx, bản tĩnh từ image chính thức), chạy bên trong container lab:
# người học build/xoá/mở cổng thoải mái mà không đụng image, container hay cổng của máy.
docker create --name ql-build-cli docker:dind >/dev/null
tmp=$(mktemp -d)
docker cp ql-build-cli:/usr/local/bin "$tmp/bin"
docker cp ql-build-cli:/usr/local/libexec/docker/cli-plugins "$tmp/cli-plugins"
rm -f "$tmp"/bin/*entrypoint* "$tmp"/bin/dind "$tmp"/bin/modprobe
docker exec ql-build mkdir -p /usr/local/libexec/docker /etc/docker
docker cp "$tmp/bin/." ql-build:/usr/local/bin/
docker cp "$tmp/cli-plugins" ql-build:/usr/local/libexec/docker/cli-plugins
docker cp docker.service ql-build:/etc/systemd/system/docker.service
rm -rf "$tmp"; docker rm ql-build-cli >/dev/null
docker cp bashrc ql-build:/opt/ql/bashrc
docker cp dump.sh ql-build:/opt/ql/dump.sh
docker cp dump_state.py ql-build:/opt/ql/dump_state.py
docker exec ql-build chmod +x /opt/ql/dump_state.py
docker exec ql-build chmod +x /opt/ql/dump.sh
docker commit ql-build "$IMG" >/dev/null
docker rm -f ql-build >/dev/null
echo "ok $IMG"
