-- SPDX-License-Identifier: GPL-2.0-only
-- Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

local INDICATORS = table.freeze({
    { key = "camera", name = "Camera", symbol = "video.fill", color = "#61bb46" },
    { key = "microphone", name = "Microphone", symbol = "microphone.fill", color = "#f5821f" },
    { key = "screenRecording", name = "Screen recording", symbol = "rectangle.inset.filled.badge.record",
        color = "#963d97" },
    { key = "systemAudio", name = "System audio recording", symbol = "waveform", color = "#963d97" },
    { key = "location", name = "Location", symbol = "location.fill", color = "#009ddc" },
})

local BODY_TOP, BODY_HEIGHT = 0.287, 0.625

local NONE = table.freeze({})

local lists = setmetatable({}, { __mode = "k" })

local privacy = { indicators = INDICATORS }

local function list(data)
    local active = {}
    for _, indicator in INDICATORS do
        local recent = data.recent[indicator.key]
        if data[indicator.key] or recent then
            local apps = recent or data.apps[indicator.key] or NONE
            local help = if #apps > 0 then `{indicator.name}: {table.concat(apps, ", ")}{if recent then " (just now)" else ""}`
                else `{indicator.name} {if recent then "just used" else "in use"}`
            active[#active + 1] = { key = indicator.key, name = indicator.name, symbol = indicator.symbol,
                color = indicator.color, recent = recent ~= nil, help = help }
        end
    end
    return active
end

function privacy.active(ctx: Context)
    local data = ctx.data.privacy
    if not data then return NONE end
    local active = lists[data]
    if not active then
        active = list(data)
        lists[data] = active
    end
    return active
end

function privacy.help(active): string
    local lines = {}
    for index, indicator in active do
        lines[index] = indicator.help
    end
    return table.concat(lines, "\n")
end

local function apple(size: number, color: string)
    return ui.symbol{ name = "apple.logo", size = size, w = size, h = size, color = color }
end

function privacy.logo(active, size: number, color: string)
    local first = active[1]
    if not first or active[#active].color == first.color then
        return apple(size, if first then first.color else color)
    end
    local colors = {}
    for _, indicator in active do
        if indicator.color ~= colors[#colors] then
            colors[#colors + 1] = indicator.color
        end
    end
    local logo, top = { w = size, h = size }, 0
    for band, tint in colors do
        local bottom = size * (BODY_TOP + BODY_HEIGHT * band / #colors)
        logo[band] = ui.stack{ w = size, h = size, apple(size, tint),
            ui.path{ mask = true, w = size, h = size,
                d = `M0 {top}H{size}V{if band == #colors then size else bottom + 1}H0Z` } }
        top = bottom
    end
    return ui.stack(logo)
end

return privacy
