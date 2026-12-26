--!strict
local STORY = "Click this paragraph to switch the popout between two widths. The text finds its new line ends by itself, the headline gets shorter when it runs out of room, and the two cards stay as high as the taller one."

local function card(title: string, body: string)
    return ui.column{ w = 0, grow = 1, stretch = true, gap = 6, radius = 12, fill = "elevatedSurface",
        pad = { x = 16, top = 14, bottom = 18 },
        ui.text{ text = title, size = 10, weight = "semibold", letterSpacing = 1.2, color = "secondaryForeground" },
        ui.text{ text = body, wrap = true, lineHeight = 17 },
    }
end

function render(ctx)
    return ui.row{ pad = { x = 8 }, onClick = ui.popout, ui.text{ text = "Fitted" } }
end

function popout(ctx)
    return ui.column{ w = if ctx.state.wide then 460 else 320, stretch = true, gap = 12,
        pad = { x = 16, top = 12, bottom = 16 }, radius = 14, fill = "surface",
        ui.row{ gap = 10,
            ui.text{ text = "This headline is cut short when there is too little room", weight = "semibold", grow = 1, wrap = true, lines = 1 },
            ui.symbol{ name = "xmark", size = 12, onClick = ui.popout },
        },
        ui.text{ key = "story", text = STORY, wrap = true, lines = 3, lineHeight = 18, color = "secondaryForeground",
            onClick = function(next) next.state.wide = not next.state.wide end },
        ui.row{ gap = 10, stretch = true,
            card("TODAY", "Dentist at four"),
            card("TOMORROW", "Breakfast with Mia, then the train to the coast at half past ten"),
        },
    }
end
