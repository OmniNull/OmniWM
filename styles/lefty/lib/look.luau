-- SPDX-License-Identifier: GPL-2.0-only
-- Lefty for OmniWM. Follows the structure of OmniWM's Sakura style, (C) 2026 OmniNull, GPL-2.0-only.

local HOVER = "foreground/0.08"
local RADIUS = { control = 10, group = 14, panel = 20 }
local DURATION = 0.18
local PANEL_GLOW = { 0.35, 0.7, 1.4, 0.35 }

local function scale(ctx): number
    local height = ctx.select("bar", "style", "height")
    return math.max(height / 40, math.min(1, height / 30))
end

local function bar(ctx, props)
    local style = ctx.select("bar", "style")
    local s = scale(ctx)
    props.gap = props.gap or 5 * s
    props.pad = props.pad or 4 * s
    props.radius = RADIUS.control * s
    if props.onClick or props.onRightClick then
        props.hover = props.hover or HOVER
    end
    if style.backgrounds then
        props.fill = props.fill or "elevatedSurface/0.8"
    end
    if style.vertical then
        props.w = props.w or style.height - 4
        return ui.column(props)
    end
    props.h = props.h or style.height - 4
    return ui.row(props)
end

local function panel(_, props)
    props.pad = props.pad or 14
    props.gap = props.gap or 12
    props.center = false
    return ui.stack{ w = props.w, h = props.h, radius = RADIUS.panel, material = "clear",
        fill = "surface", border = "border/0.8", borderWidth = 1, open = 0.2, close = 0.16,
        ui.shader{ source = "glow.metal", values = PANEL_GLOW, fps = 24, radius = RADIUS.panel },
        ui.column(props) }
end

local function group(props)
    props.pad = props.pad or 12
    props.gap = props.gap or 8
    props.radius = RADIUS.group
    props.fill = props.fill or "elevatedSurface/0.85"
    props.border = "border/0.5"
    props.borderWidth = 1
    props.center = false
    return ui.column(props)
end

local function heading(text: string, width: number?)
    return ui.row{ w = width, gap = 8,
        ui.box{ w = 6, h = 6, radius = 3, fill = "accent" },
        ui.text{ text = text, size = 14, weight = "semibold", color = "foreground" } }
end

local function button(name: string, action, props)
    local color = props.color
    props.color = nil
    props.w = props.w or 28
    props.h = props.h or 28
    props.radius = props.radius or RADIUS.control
    props.hover = props.hover or HOVER
    props.onClick = action
    props[#props + 1] = ui.symbol{ name = name, size = 14, weight = "medium", color = color or "foreground" }
    return ui.stack(props)
end

local function clockBar(ctx, m)
    if ctx.select("bar", "style", "vertical") then
        return nil
    end
    local s = scale(ctx)
    local row = { gap = 8 * s, hover = HOVER }
    if m.showIcon then
        row[#row + 1] = ui.symbol{ name = "calendar", size = 13 * s, color = "secondaryForeground" }
    end
    if m.showDate then
        row[#row + 1] = ui.text{ text = m.date, size = 13 * s, color = "secondaryForeground" }
        row[#row + 1] = ui.box{ w = 3 * s, h = 3 * s, radius = 1.5 * s, fill = "mutedForeground" }
    end
    row[#row + 1] = ui.text{ text = m.time, size = 13 * s, weight = "semibold", color = "foreground",
        reserve = "00:00 PM" }
    return bar(ctx, row)
end

local function workspaceMarker(_, workspace, style, m, occupied: boolean)
    if m.indicator ~= "numbers" or (m.compact and not style.labels) then
        return nil
    end
    local focused = workspace.focused
    local fill, color
    if focused then
        fill = if style.accents then "accent" else "foreground/0.14"
        color = if style.accents then "accentForeground" else "foreground"
    else
        fill = if occupied then "foreground/0.08" else nil
        color = if occupied then "foreground" else "secondaryForeground"
    end
    if style.textColor ~= nil then
        color = "foreground"
    end
    local size = math.min(math.max(16, math.round(m.icon * 0.95)) + 6, m.item - 2)
    local label = ui.text{ text = workspace.name, size = 13 * m.scale,
        weight = if focused then "semibold" else "medium", color = color,
        maxWidth = if m.vertical then m.item - 10 else nil }
    if utf8.len(workspace.name) == 1 then
        local long = if focused then math.round(size * 1.5) else size
        return ui.stack{ w = if m.vertical then size else long, h = if m.vertical then long else size,
            radius = size / 2, fill = fill, animate = DURATION, label }
    end
    return ui.row{ h = size, radius = size / 2, fill = fill, animate = DURATION,
        ui.box{ w = 8, h = 1 }, label, ui.box{ w = 8, h = 1 } }
end

return require("./skin")({
    base = 40,
    scale = scale,
    hover = HOVER,
    width = 320,
    bar = bar,
    panel = panel,
    group = group,
    heading = heading,
    button = button,
    primaryButton = { w = 36, h = 36, radius = 18, fill = "accent", color = "accentForeground" },
    clockBar = clockBar,
    workspaceMarker = workspaceMarker,
    workspacePill = function(pill, _, _, m)
        pill.radius = m.item / 2
    end,
    windowIcon = function(icon)
        icon.radius = 6
        icon.hoverScale = 1.08
    end,
})
