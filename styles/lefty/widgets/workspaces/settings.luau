-- SPDX-License-Identifier: GPL-2.0-only

-- Options Lefty adds to the bundled workspaces widget, which its lib/look.luau reads. This folder has no init.luau,
-- so OmniWM keeps its own widget and only adds these options.
return {
    options = {
        cover = {
            type = "string",
            title = "Cover color",
            default = "surface",
            maxLength = 15,
        },
        coverWidth = {
            type = "number",
            title = "Cover width",
            default = 616,
            min = 0,
            max = 4000,
            step = 1,
        },
        displays = {
            type = "strings",
            title = "Cover per display",
            default = {},
            maxLength = 120,
        },
    },
}
