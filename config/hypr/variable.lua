-- Shared variables, used by hyprlands/*.lua modules

local vars = {}

-- MY PROGRAMS
local HOME = os.getenv("HOME")
local function exists(p) local f = io.open(p, "r"); if f then f:close(); return true end; return false end

-- Terminal mac dinh: kitty chay fish (install.sh cung chsh -s fish)
vars.terminal    = "kitty fish"
-- thunar-themed la wrapper rieng (neu co), khong thi dung thunar
vars.fileManager = exists(HOME .. "/.local/bin/thunar-themed") and (HOME .. "/.local/bin/thunar-themed") or "thunar"

-- KEYBINDINGS
vars.mainMod = "SUPER" -- Sets "Windows" key as main modifier

local mainMod = vars.mainMod

-- Phim dieu khien Quantum Shell: goi thang IPC cua shell (qs -c caelestia ipc call <args>)
local function quantum(args)
    return hl.dsp.exec_cmd("qs -c caelestia ipc call " .. args)
end
vars.quantum = quantum

local terminal_classes = { ["kitty"] = true, ["herdr-app"] = true }
function cael_clip(k)
    local w = hl.get_active_window()
    local cls = w and w.class or ""
    local mods = terminal_classes[cls] and "CTRL SHIFT" or "CTRL"
    hl.dispatch(hl.dsp.send_shortcut({ mods = mods, key = k }))
end

-- Ghim cua so len tren cac cua so khac (hien tren moi workspace). Cua so tiled se duoc chuyen sang floating truoc.
-- Bam lai de bo ghim. Keo cua so: SUPER + giu chuot trai (hoac keo thanh tieu de).
function cael_toggle_pin()
    local w = hl.get_active_window()
    if not w then return end
    if not w.floating then hl.dispatch(hl.dsp.window.float({ action = "enable" })) end
    hl.dispatch(hl.dsp.window.pin({ action = "toggle" }))
    pcall(function() hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top" })) end)
end

-- Each entry: { key = "<bind string>", desc = "<nhom>|<mo ta>", action = <hl.dsp dispatcher>, opts = <optional hl.bind opts> }
-- desc hien trong bang phim tat (SUPER + S hoac SUPER + /, modules/shortcuts); khong co desc thi phim khong hien.
-- Chuoi goc la khoa cua i18n/strings.js; viet thang tieng Viet cung duoc (hien nguyen van).
-- Phim cung desc duoc gop vao mot dong.
-- Consumed by hyprlands/keybinds.lua, which just loops over this list and calls hl.bind.
vars.keybinds = {
    -- Mo terminal (kitty + fish)
    { key = mainMod .. " + RETURN",         desc = "Aplicaciones|Terminal", action = hl.dsp.exec_cmd(vars.terminal) },
    { key = "CTRL + ALT + T",               desc = "Aplicaciones|Terminal", action = hl.dsp.exec_cmd(vars.terminal) },
    { key = mainMod .. " + SHIFT + RETURN", desc = "Aplicaciones|Terminal con btop", action = hl.dsp.exec_cmd(vars.terminal .. " -e btop") }, -- terminal chay btop
    { key = mainMod .. " + Q", desc = "Aplicaciones|Terminal", action = hl.dsp.exec_cmd(vars.terminal) },   -- SUPER+Q: mo terminal
    -- Copy/paste kieu macOS: cael_clip() gui CTRL+C/V (CTRL+SHIFT+C/V trong terminal)
    { key = mainMod .. " + C", desc = "Aplicaciones|Copiar", action = function() cael_clip("c") end },   -- SUPER+C: copy
    { key = mainMod .. " + V", desc = "Aplicaciones|Pegar", action = function() cael_clip("v") end },   -- SUPER+V: paste
    -- SUPER+SHIFT+C: gui CTRL+C that thang toi cua so dang focus (terminal: ngat tien trinh dang chay, SIGINT)
    { key = mainMod .. " + SHIFT + C", desc = "Aplicaciones|Enviar Ctrl+C a la ventana", action = function() hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "c" })) end },
    { key = mainMod .. " + X", desc = "Ventanas|Cerrar ventana", action = hl.dsp.window.close() },           -- SUPER+X: dong rieng cua so dang focus (kill se giet ca tien trinh, dong het cua so Brave)
    { key = mainMod .. " + M", desc = "System|Salir de Hyprland", action = hl.dsp.exec_cmd("command -v hyprshutdown >/dev/null 2>&1 && hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'") },
    { key = mainMod .. " + E", desc = "Aplicaciones|Gestor de archivos", action = hl.dsp.exec_cmd(vars.fileManager) },
    { key = "CTRL + SHIFT + Escape", desc = "Quantum Shell|Monitor de actividad", action = quantum("shell activityMonitor") }, -- Activity Monitor (thay Task Manager)
    { key = mainMod .. " + R", desc = "Quantum Shell|Spotlight", action = quantum("shell spotlight") }, -- Spotlight (thay hyprlauncher)
    { key = mainMod .. " + SPACE", desc = "Quantum Shell|Spotlight", action = quantum("shell spotlight") }, -- Spotlight (nhu Cmd+Space cua macOS)
    -- Esc: dang fullscreen -> thoat va dua cua so ve full vung lam viec (cael_esc trong minimize.lua).
    -- non_consuming = app van nhan Esc (vim, hop thoai...); khong fullscreen thi khong lam gi.
    { key = "Escape", desc = "Ventanas|Salir de pantalla completa", action = function() if cael_esc then cael_esc() end end, opts = { non_consuming = true } },
    -- ALT+TAB: chuyen cua so trong workspace hien tai (kieu Cmd+Tab cua macOS, Quantum Shell).
    -- Giu ALT bam TAB de chon cua so ke tiep, tha ALT de chuyen toi.
    -- Tha ALT chi goi shell khi trinh chuyen dang mo (co cael_sw_open).
    { key = "ALT + TAB", desc = "Ventanas|Cambiar de ventana", action = function()
        cael_sw_open = true
        hl.dispatch(quantum("switcher next"))
    end },
    { key = "ALT + ALT_L", action = function()
        if cael_sw_open then cael_sw_open = false; hl.dispatch(quantum("switcher commit")) end
    end, opts = { release = true, non_consuming = true } },
    { key = "ALT + ALT_R", action = function()
        if cael_sw_open then cael_sw_open = false; hl.dispatch(quantum("switcher commit")) end
    end, opts = { release = true, non_consuming = true } },
    -- SUPER+~ (grave): chuyen giua cac cua so cung app dang mo (SHIFT = nguoc lai), xem cael_cycle_app trong minimize.lua
    { key = mainMod .. " + grave",         desc = "Ventanas|Siguiente ventana de la misma app", action = function() if cael_cycle_app then cael_cycle_app(1) end end },
    { key = mainMod .. " + SHIFT + grave", desc = "Ventanas|Ventana anterior de la misma app", action = function() if cael_cycle_app then cael_cycle_app(-1) end end },
    -- SUPER+T: ghim / bo ghim cua so dang focus (luon nam tren cac cua so khac)
    { key = mainMod .. " + T", desc = "Ventanas|Fijar / soltar ventana", action = function() cael_toggle_pin() end },
    { key = mainMod .. " + P", desc = "Ventanas|Modo pseudo", action = hl.dsp.window.pseudo() },
    { key = mainMod .. " + J", desc = "Ventanas|Cambiar la división", action = hl.dsp.layout("togglesplit") }, -- dwindle only

    -- Quantum Shell (qs -c caelestia): cac phim shell. Da bo cac phim caelestia:* / caelth
    -- (shell hien tai khong dang ky global shortcut do, caelth khong co tren may).
    { key = mainMod .. " + SUPER_L", desc = "Quantum Shell|Launchpad", action = quantum("launchpad toggle"), opts = { release = true } }, -- Tap SUPER: Launchpad
    { key = mainMod .. " + A",         desc = "Quantum Shell|Centro de control", action = quantum("shell controlCenter") },  -- Trung tam dieu khien
    { key = mainMod .. " + N",         desc = "Quantum Shell|Centro de control", action = quantum("shell controlCenter") },  -- Thong bao
    { key = mainMod .. " + SHIFT + X", desc = "Quantum Shell|Menú de apagado", action = quantum("shell session") },        -- Menu tat may (SUPER+X da dung de dong app)
    { key = mainMod .. " + L",         desc = "Quantum Shell|Bloquear", action = quantum("lock lock") },            -- Khoa man hinh
    { key = mainMod .. " + W",         desc = "Quantum Shell|Fondo de pantalla", action = quantum("shell wallpapers") },     -- Chon hinh nen
    { key = mainMod .. " + I",         desc = "Quantum Shell|Ajustes del Sistema", action = quantum("shell personalize") },    -- Personalizar
    { key = mainMod .. " + SHIFT + V", desc = "Quantum Shell|Portapapeles", action = quantum("shell clipboard") },      -- Lich su clipboard

    { key = mainMod .. " + slash",     desc = "Quantum Shell|Atajos de teclado", action = quantum("shell shortcuts") }, -- Bang phim tat
    { key = mainMod .. " + S",         desc = "Quantum Shell|Atajos de teclado", action = quantum("shell shortcuts") }, -- Bang phim tat

    -- SUPER + mui ten: chia doi cua so (trai/phai/tren/duoi; bam 2 phim -> goc 1/4), xem hyprlands/snap.lua.
    -- SUPER + SHIFT + mui ten: doi cho cua so hien tai voi cua so o huong do (hyprlands/snap.lua)
    { key = mainMod .. " + SHIFT + left",  desc = "Ventanas|Intercambiar ventanas", action = function() cael_swap("left") end },
    { key = mainMod .. " + SHIFT + right", desc = "Ventanas|Intercambiar ventanas", action = function() cael_swap("right") end },
    { key = mainMod .. " + SHIFT + up",    desc = "Ventanas|Intercambiar ventanas", action = function() cael_swap("up") end },
    { key = mainMod .. " + SHIFT + down",  desc = "Ventanas|Intercambiar ventanas", action = function() cael_swap("down") end },
    -- (Chuyen focus giua cac cua so dung ALT + A/S/D/W ben duoi.)
    { key = mainMod .. " + left",  desc = "Ventanas|Dividir la pantalla", action = function() cael_snap("left") end },
    { key = mainMod .. " + right", desc = "Ventanas|Dividir la pantalla", action = function() cael_snap("right") end },
    { key = mainMod .. " + up",    desc = "Ventanas|Dividir la pantalla", action = function() cael_snap("up") end },
    { key = mainMod .. " + down",  desc = "Ventanas|Dividir la pantalla", action = function() cael_snap("down") end },

    -- ALT + A/S/D/W: focus window left/down/right/up
    { key = "ALT + A", desc = "Ventanas|Enfocar ventana vecina", action = hl.dsp.focus({ direction = "left" }) },
    { key = "ALT + D", desc = "Ventanas|Enfocar ventana vecina", action = hl.dsp.focus({ direction = "right" }) },
    { key = "ALT + W", desc = "Ventanas|Enfocar ventana vecina", action = hl.dsp.focus({ direction = "up" }) },
    { key = "ALT + S", desc = "Ventanas|Enfocar ventana vecina", action = hl.dsp.focus({ direction = "down" }) },

    -- ALT + SHIFT + A/S/D/W: move window left/down/right/up
    { key = "ALT + SHIFT + A", desc = "Ventanas|Mover ventana en el mosaico", action = hl.dsp.window.move({ direction = "left" }) },
    { key = "ALT + SHIFT + D", desc = "Ventanas|Mover ventana en el mosaico", action = hl.dsp.window.move({ direction = "right" }) },
    { key = "ALT + SHIFT + W", desc = "Ventanas|Mover ventana en el mosaico", action = hl.dsp.window.move({ direction = "up" }) },
    { key = "ALT + SHIFT + S", desc = "Ventanas|Mover ventana en el mosaico", action = hl.dsp.window.move({ direction = "down" }) },

    -- Screenshot vung chon (SUPER+SHIFT+S, giong Shift+Print)
    { key = mainMod .. " + SHIFT + S", desc = "Capturas|Capturar una zona", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh") },

    -- Quay man hinh (gpu-screen-recorder): bam de bat dau, bam lai de dung va luu ~/Videos/Recordings
    { key = mainMod .. " + SHIFT + R", desc = "Capturas|Grabar pantalla (otra vez: detener)", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screen-record.sh") },            -- toan man hinh
    { key = mainMod .. " + ALT + R",   desc = "Capturas|Grabar una zona", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screen-record.sh --region") },   -- chon vung

    -- Scroll through existing workspaces with mainMod + scroll
    { key = mainMod .. " + mouse_down", desc = "Escritorios|Escritorio siguiente / anterior", action = hl.dsp.focus({ workspace = "e+1" }) },
    { key = mainMod .. " + mouse_up",   desc = "Escritorios|Escritorio siguiente / anterior", action = hl.dsp.focus({ workspace = "e-1" }) },

    -- Move/resize windows with mainMod + LMB/RMB and dragging
    { key = mainMod .. " + mouse:272", desc = "Ventanas|Mover ventana", action = hl.dsp.window.drag(),   opts = { mouse = true } },
    { key = mainMod .. " + mouse:273", desc = "Ventanas|Cambiar tamaño", action = hl.dsp.window.resize(), opts = { mouse = true } },
    -- Keo cua so toi sat canh/goc man hinh roi tha -> tu chia doi / 1/4 (hyprlands/snap.lua).
    -- Khong dung phim phu de bat ca keo thanh tieu de; non_consuming de chuot van den app.
    { key = "mouse:272", action = function() cael_snap_press() end,   opts = { non_consuming = true } },
    { key = "mouse:272", action = function() cael_snap_release() end, opts = { release = true, non_consuming = true } },

    -- Screenshot (popup thong bao Open/Save sau khi chup, xem README caelestia-cli)
    { key = "Print",         desc = "Capturas|Capturar toda la pantalla", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh --full") },
    { key = "SHIFT + Print", desc = "Capturas|Capturar una zona", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh") },

    -- Laptop multimedia keys for volume and LCD brightness
    { key = "XF86AudioRaiseVolume",  desc = "System|Subir volumen", action = hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), opts = { locked = true, repeating = true } },
    { key = "XF86AudioLowerVolume",  desc = "System|Bajar volumen", action = hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),      opts = { locked = true, repeating = true } },
    { key = "XF86AudioMute",         desc = "System|Silenciar", action = hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     opts = { locked = true, repeating = true } },
    { key = "XF86AudioMicMute",      desc = "System|Silenciar micrófono", action = hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),   opts = { locked = true, repeating = true } },
    { key = "XF86MonBrightnessUp",   desc = "System|Subir brillo", action = hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"),                  opts = { locked = true, repeating = true } },
    { key = "XF86MonBrightnessDown", desc = "System|Bajar brillo", action = hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"),                  opts = { locked = true, repeating = true } },

    -- Requires playerctl
    { key = "XF86AudioNext",  desc = "System|Pista siguiente", action = hl.dsp.exec_cmd("playerctl next"),       opts = { locked = true } },
    { key = "XF86AudioPause", desc = "System|Reproducir / pausar", action = hl.dsp.exec_cmd("playerctl play-pause"), opts = { locked = true } },
    { key = "XF86AudioPlay",  desc = "System|Reproducir / pausar", action = hl.dsp.exec_cmd("playerctl play-pause"), opts = { locked = true } },
    { key = "XF86AudioPrev",  desc = "System|Pista anterior", action = hl.dsp.exec_cmd("playerctl previous"),   opts = { locked = true } },
}

-- Switch workspaces with mainMod + [0-9]
-- Move active window to a workspace with mainMod + SHIFT + [0-9]
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    table.insert(vars.keybinds, { key = mainMod .. " + " .. key,         desc = "Escritorios|Ir al escritorio", action = function() cael_goto_ws(i) end })
    table.insert(vars.keybinds, { key = mainMod .. " + SHIFT + " .. key, desc = "Escritorios|Mover ventana al escritorio", action = hl.dsp.window.move({ workspace = i }) })
end

return vars
