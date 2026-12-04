-- SPDX-License-Identifier: GPL-2.0-only

return {
    theme = "lefty",
    leading = { "apple-menu", "app-menu", "omniwm", "workspaces" },
    center = {},
    trailing = {},
    priority = { "omniwm", "apple-menu", "app-menu", "workspaces" },
    hiddenBarWidget = "hidden-bar",
    systemStatsWidget = "system-stats",
    widgets = {
        workspaces = {
            indicator = "numbers",
        },
    },
    workspaceBar = {
        position = "overlappingMenuBar",
        fullWidth = false,
        notchMode = "fillLeftOfNotch",
        height = 30,
        reserveLayoutSpace = true,
        transparentBackground = false,
        solidBlackBackground = false,
        backgroundOpacity = 1,
        showItemBackgrounds = false,
        showAccentHighlights = true,
        showLabels = true,
        barFill = "surface",
    },
}
