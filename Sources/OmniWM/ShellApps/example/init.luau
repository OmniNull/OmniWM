--!strict
local TITLE = "OmniShell Example"
local LONG = "Drag the edge of the window. The text finds its new line ends, both cards stay as high as the taller one, and nothing in this window calculates a width."

local function setShared(ctx: Context, key: string, value: string)
    if ctx.instance then ctx.instance.state[key] = value end
end

local function apply(ctx: Context)
    local draft = ctx.state.draft or ""
    setShared(ctx, "result", if draft == "" then "Type something first." else "You wrote: " .. draft)
end

local function open(child: string)
    return function(ctx: Context)
        omniwm.windows.open(child, function(result) ctx.state.dialogError = result.error end)
    end
end

local function button(key: string, label: string, fill: Color, action: Click)
    return ui.row{ key = key, pad = { x = 14, y = 9 }, radius = 8, fill = fill, onClick = action,
        ui.text{ text = label, color = "foreground" } }
end

local function card(title: string, body: string)
    return ui.column{ w = 0, grow = 1, stretch = true, gap = 6, radius = 12, fill = "elevatedSurface",
        pad = { x = 16, top = 14, bottom = 18 },
        ui.text{ text = title, weight = "semibold", color = "foreground" },
        ui.text{ text = body, wrap = true, lineHeight = 17, color = "secondaryForeground" } }
end

return {
    views = {
        window = function(ctx)
            return ui.column{ grow = 1, stretch = true, scroll = true, gap = 16, fill = "background",
                pad = { x = 24, top = 14, bottom = 24 },
                ui.row{ gap = 12,
                    ui.text{ text = ctx.instance.state.heading or TITLE, grow = 1, wrap = true, lines = 1,
                        size = 22, letterSpacing = -0.4, color = "foreground" },
                    button("preferences", "Preferences", "elevatedSurface", open("preferences")),
                },
                ui.text{ key = "result", text = ctx.state.dialogError or ctx.instance.state.result or "Resize the window, then type and press Apply.",
                    wrap = true, size = 15, lineHeight = 22, color = "foreground" },
                ui.row{ gap = 12, stretch = true, card("Short", "One line."), card("Long", LONG) },
                ui.row{ gap = 12,
                    ui.input{ key = "draft", w = 0, grow = 1, h = 36,
                        text = ctx.state.draft or "", placeholder = "Type a message", color = "foreground",
                        onChange = function(next, event) next.state.draft = event.text or "" end,
                        onCommit = apply,
                    },
                    button("apply", "Apply", "accent", apply),
                    button("delete", "Delete", "accent", open("confirm")),
                },
            }
        end,
        preferences = function(ctx)
            local width: number = ctx.view.w
            return ui.column{ w = width, h = ctx.view.h, pad = 16, gap = 12, fill = "background",
                ui.text{ text = "Preferences", size = 20, color = "foreground" },
                ui.text{ text = "Edit the heading while the main window stays usable.",
                    wrap = true, color = "secondaryForeground" },
                ui.input{ key = "heading", w = width - 32, h = 36,
                    text = ctx.instance.state.heading or TITLE, color = "foreground",
                    onChange = function(next, event) setShared(next, "heading", event.text or "") end },
                ui.stack{ key = "close-preferences", w = 120, h = 36, fill = "elevatedSurface", radius = 8,
                    onClick = function() omniwm.windows.close("preferences") end,
                    ui.text{ text = "Close", color = "foreground" } },
            }
        end,
        confirm = function(ctx)
            local width: number = ctx.view.w
            return ui.column{ w = width, h = ctx.view.h, pad = 16, gap = 12, fill = "background",
                ui.text{ text = "Delete the result?", size = 20, color = "foreground" },
                ui.text{ text = "Your draft stays in the main window.", color = "secondaryForeground" },
                ui.input{ key = "note", w = width - 32, h = 28,
                    text = ctx.state.note or "", placeholder = "Optional note", color = "foreground",
                    onChange = function(next, event) next.state.note = event.text or "" end },
                ui.row{ gap = 12,
                    ui.stack{ key = "confirm", w = 120, h = 36, fill = "accent", radius = 8,
                        onClick = function(next)
                            setShared(next, "result", "Deleted.")
                            omniwm.windows.close("confirm")
                        end,
                        ui.text{ text = "Confirm", color = "foreground" } },
                    ui.stack{ key = "cancel", w = 120, h = 36, fill = "surface", radius = 8,
                        onClick = function() omniwm.windows.close("confirm") end,
                        ui.text{ text = "Cancel", color = "foreground" } },
                },
            }
        end,
    },
}
