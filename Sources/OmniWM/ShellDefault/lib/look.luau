-- SPDX-License-Identifier: GPL-2.0-only
-- Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

return require("./skin")({
    capsules = true,
    commandPalettePanel = function(ctx, props)
        props.radius = 28
        props.material = "glass"
        if ctx.data.commandPalette and ctx.data.commandPalette.desktopTheme then
            props.fill = "surface/0.90"
        end
        props.center = false
        return ui.column(props)
    end,
})
