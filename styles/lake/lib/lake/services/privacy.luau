local privacy = require("../../privacy")

local function snapshot(ctx)
    return ctx.data.privacy
end

local function label(ctx)
    local data = snapshot(ctx)
    if not data then return "Privacy status unavailable" end
    local live, recent = {}, {}
    for _, indicator in privacy.active(ctx) do
        table.insert(if indicator.recent then recent else live, indicator.name)
    end
    if #live > 0 then return table.concat(live, ", ") .. " in use" end
    if #recent > 0 then return table.concat(recent, ", ") .. " just used" end
    return if data.screenRecording == nil then "Microphone and camera idle" else "Nothing in use"
end

return table.freeze({ snapshot = snapshot, active = privacy.active, indicators = privacy.indicators, label = label,
    activity = function(ctx)
        return { priority = if #privacy.active(ctx) > 0 then 75 else 0, label = label(ctx) }
    end })
