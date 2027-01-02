------------------------------------------------------------
---- MENU NUT XANH KIEU macOS                           ----
------------------------------------------------------------
-- Re chuot tren nut xanh khoang nua giay: menu "toan man hinh / nua trai / nua phai".
-- hyprbars va headerbar GTK khong co su kien hover, nen o day hoi vi tri con tro 8 lan/giay va chi
-- xet cua so dang focus (khong bi cua so khac che). Menu do Quantum Shell ve (modules/windowmenu).
-- App QML (components/window) tu goi cael_zoom_hover() khi re len nut xanh cua no.

local TICK, DELAY = 120, 4           -- ms; so nhip phai dung yen tren nut truoc khi mo
local MENU_W, MENU_H = 280, 100      -- = kich thuoc trong WindowMenu.qml

-- Nut xanh cua headerbar GTK tu ve, tinh tu goc tren-trai cua so (xem KINDS trong dblclick.lua)
local OWN = { gtk3 = { 63, 12, 82, 31 }, adw = { 66, 12, 85, 31 } }

local shown = nil                    -- { addr, btn = {x1,y1,x2,y2}, menu = {...} }
local over, waiting = 0, nil

local function inside(r, c) return c.x >= r[1] and c.x <= r[3] and c.y >= r[2] and c.y <= r[4] end

local function button_rect(w)
    if not w.at or (w.fullscreen or 0) ~= 0 or w.class == "org.quickshell" then return nil end
    local x, y = w.at.x, w.at.y
    local own = cael_own_header and cael_own_header(w.class)
    if own then
        local r = OWN[own.kind]
        return r and { x + r[1], y + r[2], x + r[3], y + r[4] }
    end
    if not (hl.plugin and hl.plugin.hyprbars) or not CAEL_BAR_HEIGHT then return nil end
    -- bar_padding 9 + 2 nut 16px cach nhau 12
    return { x + 63, y - CAEL_BAR_HEIGHT + 5, x + 83, y - 5 }
end

local function hide()
    shown = nil
    hl.exec_cmd("qs -c caelestia ipc call windowmenu close")
end

local function show(w, btn)
    local m = hl.get_active_monitor()
    if not m or not w.address then return end
    local scale = (m.scale and m.scale > 0) and m.scale or 1
    local x = math.floor(math.max(m.x + 4, math.min(btn[1] - 8, m.x + m.width / scale - MENU_W - 4)))
    local y = math.floor(btn[4] + 6)
    shown = { addr = w.address, x = w.at.x, y = w.at.y, btn = btn, menu = { x, y, x + MENU_W, y + MENU_H } }
    hl.exec_cmd(string.format("qs -c caelestia ipc call windowmenu open %s %d %d %s",
        m.name, x - m.x, y - m.y, w.address))
end

-- App QML: con tro dang nam tren nut xanh cua chinh no
function cael_zoom_hover()
    local w, c = hl.get_active_window(), hl.get_cursor_pos()
    if shown or not w or not c or w.class ~= "org.quickshell" or (w.fullscreen or 0) ~= 0 then return end
    if not inside({ w.at.x, w.at.y, w.at.x + w.size.x, w.at.y + w.size.y }, c) then return end
    local x, y = math.floor(c.x), math.floor(c.y)
    show(w, { x - 10, y - 10, x + 10, y + 10 })
end

function cael_zoom_action(action, addr)
    shown = nil
    over = -1000                      -- khong mo lai ngay neu con tro con tren nut
    if action == "full" then
        pcall(hl.dispatch, hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle", window = "address:" .. addr }))
    elseif cael_tile then
        cael_tile(addr, action)
    end
end

hl.timer(function()
    local c = hl.get_cursor_pos()
    if not c then return end
    local w = hl.get_active_window()
    if shown then
        -- giu menu khi con tro o tren nut, trong menu, hoac khe giua hai cai
        local b, m = shown.btn, shown.menu
        local bridge = { b[1] - 8, b[2], b[3] + 8, m[2] }
        local moved = w and w.address == shown.addr and w.at and (w.at.x ~= shown.x or w.at.y ~= shown.y)
        if moved or not (inside(b, c) or inside(m, c) or inside(bridge, c)) then hide() end
        return
    end
    local r = w and button_rect(w)
    if not r or not inside(r, c) then
        over, waiting = 0, nil
        return
    end
    if waiting ~= w.address then over, waiting = 0, w.address end
    over = over + 1
    if over == DELAY then show(w, r) end
end, { timeout = TICK, type = "repeat" })
