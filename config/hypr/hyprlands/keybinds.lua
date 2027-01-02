local vars = require("variable")

-- All keybind/action pairs live in variable.lua (vars.keybinds); bind them here.
for _, kb in ipairs(vars.keybinds) do
    local opts = {}
    for name, value in pairs(kb.opts or {}) do opts[name] = value end
    -- la descripcion es lo que muestra Ajustes -> Teclado (hyprctl binds)
    opts.description = kb.desc
    hl.bind(kb.key, kb.action, opts)
end
