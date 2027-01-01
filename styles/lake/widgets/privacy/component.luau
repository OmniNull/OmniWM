local service = require("../lib/lake/services/privacy")
local view = require("../lib/lake/view")

return { views = { compact = function(ctx)
    local shown
    for _, indicator in service.active(ctx) do
        if not shown or shown.recent and not indicator.recent then shown = indicator end
    end
    local state = if not service.snapshot(ctx) then "—" elseif not shown then "Idle"
        elseif shown.recent then "Just used" else "In use"
    return view.compact(ctx, if shown then shown.symbol else "microphone.fill", state, "#fb923c")
end, expanded = function(ctx)
    local data = service.snapshot(ctx)
    local rows = { gap = 16, align = "top", dy = (ctx.view.props or {}).top or 0,
        ui.text{ text = service.label(ctx), size = 16, color = view.foreground } }
    local active = {}
    for _, indicator in service.active(ctx) do
        active[indicator.key] = indicator.help
    end
    for _, indicator in if data then service.indicators else {} do
        local help = active[indicator.key]
        rows[#rows + 1] = ui.row{ gap = 10,
            ui.symbol{ name = indicator.symbol, size = 20, color = if help then "#fb923c" else view.secondary },
            ui.text{ text = help or indicator.name .. (if data[indicator.key] == nil then ": unknown" else ": idle"),
                color = view.secondary } }
    end
    return ui.column(rows)
end }, activity = service.activity }
