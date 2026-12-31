-------------------
---- AUTOSTART ----
-------------------

-- See https://wiki.hypr.land/Configuring/Basics/Autostart/

hl.on("hyprland.start", function()
    -- quantumd do systemd bat (config/systemd/quantumd.service). Neu phien truoc bi crash thi daemon con giu
    -- bien moi truong cu: nap lai bien cua phien nay roi khoi dong lai
    hl.exec_cmd("systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE && systemctl --user restart quantumd.service")
    hl.exec_cmd("fcitx5 -d")          -- Bo go tieng Viet (fcitx5)
    -- Shell: dung CLI caelestia neu co, khong thi chay thang Quickshell (config ~/.config/quickshell/caelestia)
    hl.exec_cmd("command -v caelestia >/dev/null && caelestia shell -d || qs -c caelestia -d")
    hl.exec_cmd("~/.config/quickshell/caelestia/scripts/idle-watch.sh")
    hl.exec_cmd("wl-paste --watch cliphist store")  -- lich su clipboard cho launcher
    hl.exec_cmd("blueman-applet")
    hl.exec_cmd("/usr/lib/polkit-kde-authentication-agent-1")
end)
