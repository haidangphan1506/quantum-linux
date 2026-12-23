local vars = require("variable")

-- All keybind/action pairs live in variable.lua (vars.keybinds); bind them here.
for _, kb in ipairs(vars.keybinds) do
    local opts = kb.opts or {}
    opts.description = kb.desc -- doc lai bang `hyprctl binds -j` (modules/shortcuts)
    hl.bind(kb.key, kb.action, opts)
end
