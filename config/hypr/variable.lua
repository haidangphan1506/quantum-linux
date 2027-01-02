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

-- Each entry: { key = "<bind string>", action = <hl.dsp dispatcher>, opts = <optional hl.bind opts> }
-- Consumed by hyprlands/keybinds.lua, which just loops over this list and calls hl.bind.
-- Zoom de accesibilidad: amplía alrededor del puntero (cursor:zoom_factor, 1 = normal)
local zoom = 1
local function zoom_by(step)
    zoom = math.max(1, math.min(5, zoom + step))
    hl.config({ cursor = { zoom_factor = zoom } })
end

vars.keybinds = {
    { key = mainMod .. " + ALT + equal", action = function() zoom_by(0.5) end, opts = { repeating = true } },
    { key = mainMod .. " + ALT + minus", action = function() zoom_by(-0.5) end, opts = { repeating = true } },
    -- Mo terminal (kitty + fish)
    { desc = "Abrir la terminal", key = mainMod .. " + RETURN",         action = hl.dsp.exec_cmd(vars.terminal) },
    { desc = "Abrir la terminal", key = "CTRL + ALT + T",               action = hl.dsp.exec_cmd(vars.terminal) },
    { desc = "Monitor de procesos en terminal", key = mainMod .. " + SHIFT + RETURN", action = hl.dsp.exec_cmd(vars.terminal .. " -e btop") }, -- terminal chay btop
    { desc = "Abrir la terminal", key = mainMod .. " + Q", action = hl.dsp.exec_cmd(vars.terminal) },   -- SUPER+Q: mo terminal
    -- Copy/paste kieu macOS: cael_clip() gui CTRL+C/V (CTRL+SHIFT+C/V trong terminal)
    { desc = "Copiar", key = mainMod .. " + C", action = function() cael_clip("c") end },   -- SUPER+C: copy
    { desc = "Pegar", key = mainMod .. " + V", action = function() cael_clip("v") end },   -- SUPER+V: paste
    -- SUPER+SHIFT+C: gui CTRL+C that thang toi cua so dang focus (terminal: ngat tien trinh dang chay, SIGINT)
    { desc = "Enviar Ctrl + C (interrumpir)", key = mainMod .. " + SHIFT + C", action = function() hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "c" })) end },
    { desc = "Cerrar la ventana", key = mainMod .. " + X", action = hl.dsp.window.close() },           -- SUPER+X: dong rieng cua so dang focus (kill se giet ca tien trinh, dong het cua so Brave)
    { desc = "Salir de Hyprland", key = mainMod .. " + M", action = hl.dsp.exec_cmd("command -v hyprshutdown >/dev/null 2>&1 && hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'") },
    { desc = "Abrir el gestor de archivos", key = mainMod .. " + E", action = hl.dsp.exec_cmd(vars.fileManager) },
    { desc = "Monitor de actividad", key = "CTRL + SHIFT + Escape", action = quantum("shell activityMonitor") }, -- Activity Monitor (thay Task Manager)
    { desc = "Búsqueda Spotlight", key = mainMod .. " + R", action = quantum("shell spotlight") }, -- Spotlight (thay hyprlauncher)
    { desc = "Búsqueda Spotlight", key = mainMod .. " + SPACE", action = quantum("shell spotlight") }, -- Spotlight (nhu Cmd+Space cua macOS)
    -- Esc: dang fullscreen -> thoat va dua cua so ve full vung lam viec (cael_esc trong minimize.lua).
    -- non_consuming = app van nhan Esc (vim, hop thoai...); khong fullscreen thi khong lam gi.
    { desc = "Salir de pantalla completa", key = "Escape", action = function() if cael_esc then cael_esc() end end, opts = { non_consuming = true } },
    -- ALT+TAB: chuyen cua so trong workspace hien tai (kieu Cmd+Tab cua macOS, Quantum Shell).
    -- Giu ALT bam TAB de chon cua so ke tiep, tha ALT de chuyen toi.
    -- Tha ALT chi goi shell khi trinh chuyen dang mo (co cael_sw_open).
    { desc = "Cambiar de ventana", key = "ALT + TAB", action = function()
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
    { desc = "Siguiente ventana de la misma app", key = mainMod .. " + grave",         action = function() if cael_cycle_app then cael_cycle_app(1) end end },
    { desc = "Ventana anterior de la misma app", key = mainMod .. " + SHIFT + grave", action = function() if cael_cycle_app then cael_cycle_app(-1) end end },
    -- SUPER+T: ghim / bo ghim cua so dang focus (luon nam tren cac cua so khac)
    { desc = "Fijar la ventana encima", key = mainMod .. " + T", action = function() cael_toggle_pin() end },
    { desc = "Modo pseudo-mosaico", key = mainMod .. " + P", action = hl.dsp.window.pseudo() },
    { desc = "Cambiar la división", key = mainMod .. " + J", action = hl.dsp.layout("togglesplit") }, -- dwindle only

    -- Quantum Shell (qs -c caelestia): cac phim shell. Da bo cac phim caelestia:* / caelth
    -- (shell hien tai khong dang ky global shortcut do, caelth khong co tren may).
    { desc = "Launchpad", key = mainMod .. " + SUPER_L", action = quantum("launchpad toggle"), opts = { release = true } }, -- Tap SUPER: Launchpad
    { desc = "Centro de control", key = mainMod .. " + A",         action = quantum("shell controlCenter") },  -- Trung tam dieu khien
    { desc = "Notificaciones", key = mainMod .. " + N",         action = quantum("shell notifications") },  -- Thong bao
    { desc = "Menú de apagado", key = mainMod .. " + SHIFT + X", action = quantum("shell session") },        -- Menu tat may (SUPER+X da dung de dong app)
    { desc = "Selector de emojis", key = mainMod .. " + CTRL + SPACE", action = hl.dsp.exec_cmd("gnome-characters") }, -- bang emoji (nhu Ctrl+Cmd+Space)
    { desc = "Asistente de voz", key = mainMod .. " + D",         action = quantum("assistant toggle") },     -- Tro ly giong noi: nghe / gui / ngat loi
    -- SUPER+SHIFT+D: tro ly doc bao cao hang ngay (services/Assistant.qml)
    { desc = "Informe diario del asistente", key = mainMod .. " + SHIFT + D", action = quantum("assistant report") },
    { desc = "Bloquear la pantalla", key = mainMod .. " + L",         action = quantum("lock lock") },            -- Khoa man hinh
    { desc = "Elegir fondo de pantalla", key = mainMod .. " + W",         action = quantum("shell wallpapers") },     -- Chon hinh nen
    { desc = "Ajustes del sistema", key = mainMod .. " + I",         action = quantum("shell personalize") },    -- Personalizar
    { desc = "Historial del portapapeles", key = mainMod .. " + SHIFT + V", action = quantum("shell clipboard") },      -- Lich su clipboard

    -- SUPER + mui ten: chia doi cua so (trai/phai/tren/duoi; bam 2 phim -> goc 1/4), xem hyprlands/snap.lua.
    -- SUPER + SHIFT + mui ten: doi cho cua so hien tai voi cua so o huong do (hyprlands/snap.lua)
    { desc = "Intercambiar con la ventana de izquierda", key = mainMod .. " + SHIFT + left",  action = function() cael_swap("left") end },
    { desc = "Intercambiar con la ventana de derecha", key = mainMod .. " + SHIFT + right", action = function() cael_swap("right") end },
    { desc = "Intercambiar con la ventana de arriba", key = mainMod .. " + SHIFT + up",    action = function() cael_swap("up") end },
    { desc = "Intercambiar con la ventana de abajo", key = mainMod .. " + SHIFT + down",  action = function() cael_swap("down") end },
    -- (Chuyen focus giua cac cua so dung ALT + A/S/D/W ben duoi.)
    { desc = "Acoplar la ventana a izquierda", key = mainMod .. " + left",  action = function() cael_snap("left") end },
    { desc = "Acoplar la ventana a derecha", key = mainMod .. " + right", action = function() cael_snap("right") end },
    { desc = "Acoplar la ventana a arriba", key = mainMod .. " + up",    action = function() cael_snap("up") end },
    { desc = "Acoplar la ventana a abajo", key = mainMod .. " + down",  action = function() cael_snap("down") end },

    -- ALT + A/S/D/W: focus window left/down/right/up
    { desc = "Enfocar la ventana de izquierda", key = "ALT + A", action = hl.dsp.focus({ direction = "left" }) },
    { desc = "Enfocar la ventana de derecha", key = "ALT + D", action = hl.dsp.focus({ direction = "right" }) },
    { desc = "Enfocar la ventana de arriba", key = "ALT + W", action = hl.dsp.focus({ direction = "up" }) },
    { desc = "Enfocar la ventana de abajo", key = "ALT + S", action = hl.dsp.focus({ direction = "down" }) },

    -- ALT + SHIFT + A/S/D/W: move window left/down/right/up
    { desc = "Mover la ventana hacia izquierda", key = "ALT + SHIFT + A", action = hl.dsp.window.move({ direction = "left" }) },
    { desc = "Mover la ventana hacia derecha", key = "ALT + SHIFT + D", action = hl.dsp.window.move({ direction = "right" }) },
    { desc = "Mover la ventana hacia arriba", key = "ALT + SHIFT + W", action = hl.dsp.window.move({ direction = "up" }) },
    { desc = "Mover la ventana hacia abajo", key = "ALT + SHIFT + S", action = hl.dsp.window.move({ direction = "down" }) },

    -- Screenshot vung chon (SUPER+S). Scratchpad "magic" cu da bo phim nay.
    { desc = "Capturar una zona", key = mainMod .. " + S", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh") },

    -- Nhan chu trong anh (Live Text): chon vung -> chu duoc chep vao clipboard
    { desc = "Copiar texto de la pantalla (OCR)", key = mainMod .. " + SHIFT + T", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/ocr-region.sh") },

    -- Quay man hinh (gpu-screen-recorder): bam de bat dau, bam lai de dung va luu ~/Videos/Recordings
    { desc = "Grabar la pantalla (iniciar o detener)", key = mainMod .. " + SHIFT + R", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screen-record.sh") },            -- toan man hinh
    { desc = "Grabar una zona", key = mainMod .. " + ALT + R",   action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screen-record.sh --region") },   -- chon vung

    -- Scroll through existing workspaces with mainMod + scroll
    { desc = "Escritorio siguiente", key = mainMod .. " + mouse_down", action = hl.dsp.focus({ workspace = "e+1" }) },
    { desc = "Escritorio anterior", key = mainMod .. " + mouse_up",   action = hl.dsp.focus({ workspace = "e-1" }) },

    -- Move/resize windows with mainMod + LMB/RMB and dragging
    { desc = "Arrastrar la ventana", key = mainMod .. " + mouse:272", action = hl.dsp.window.drag(),   opts = { mouse = true } },
    { desc = "Cambiar el tamaño de la ventana", key = mainMod .. " + mouse:273", action = hl.dsp.window.resize(), opts = { mouse = true } },
    -- Keo cua so toi sat canh/goc man hinh roi tha -> tu chia doi / 1/4 (hyprlands/snap.lua).
    -- Khong dung phim phu de bat ca keo thanh tieu de; non_consuming de chuot van den app.
    { key = "mouse:272", action = function() cael_snap_press() end,   opts = { non_consuming = true } },
    { key = "mouse:272", action = function() cael_snap_release() end, opts = { release = true, non_consuming = true } },

    -- Screenshot (popup thong bao Open/Save sau khi chup, xem README caelestia-cli)
    { desc = "Capturar toda la pantalla", key = "Print",         action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh --full") },
    { desc = "Capturar una zona", key = "SHIFT + Print", action = hl.dsp.exec_cmd("~/.config/hypr/scripts/screenshot-region.sh") },

    -- Laptop multimedia keys for volume and LCD brightness
    { desc = "Subir el volumen", key = "XF86AudioRaiseVolume",  action = hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), opts = { locked = true, repeating = true } },
    { desc = "Bajar el volumen", key = "XF86AudioLowerVolume",  action = hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),      opts = { locked = true, repeating = true } },
    { desc = "Silenciar el sonido", key = "XF86AudioMute",         action = hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     opts = { locked = true, repeating = true } },
    { desc = "Silenciar el micrófono", key = "XF86AudioMicMute",      action = hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),   opts = { locked = true, repeating = true } },
    { desc = "Subir el brillo", key = "XF86MonBrightnessUp",   action = hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"),                  opts = { locked = true, repeating = true } },
    { desc = "Bajar el brillo", key = "XF86MonBrightnessDown", action = hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"),                  opts = { locked = true, repeating = true } },

    -- Requires playerctl
    { desc = "Siguiente canción", key = "XF86AudioNext",  action = hl.dsp.exec_cmd("playerctl next"),       opts = { locked = true } },
    { desc = "Reproducir o pausar", key = "XF86AudioPause", action = hl.dsp.exec_cmd("playerctl play-pause"), opts = { locked = true } },
    { desc = "Reproducir o pausar", key = "XF86AudioPlay",  action = hl.dsp.exec_cmd("playerctl play-pause"), opts = { locked = true } },
    { desc = "Canción anterior", key = "XF86AudioPrev",  action = hl.dsp.exec_cmd("playerctl previous"),   opts = { locked = true } },
}

-- Switch workspaces with mainMod + [0-9]
-- Move active window to a workspace with mainMod + SHIFT + [0-9]
for i = 1, 10 do
    local key = i % 10 -- 10 maps to key 0
    table.insert(vars.keybinds, { desc = "Ir al escritorio " .. i, key = mainMod .. " + " .. key,         action = function() cael_goto_ws(i) end })
    table.insert(vars.keybinds, { desc = "Mover la ventana al escritorio " .. i, key = mainMod .. " + SHIFT + " .. key, action = hl.dsp.window.move({ workspace = i }) })
end

return vars
