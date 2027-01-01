-- SPDX-License-Identifier: GPL-2.0-only
-- Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

local button = require("../lib/menu-button")
local privacy = require("../lib/privacy")

function render(ctx: Context)
    if not ctx.select("bar", "style", "hidesMenuBar") then
        return ui.box{ w = 0, h = 0 }
    end
    local active = privacy.active(ctx)
    return button.render(ctx, {
        logo = function(size) return privacy.logo(active, size, "foreground") end,
        action = "menu apple", help = if #active > 0 then privacy.help(active) else "Apple Menu",
    })
end
