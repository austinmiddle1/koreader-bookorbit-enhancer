--[[--
Which parts of the Enhancer are working. Each part works by hooking into KOReader's or BookOrbit's code; if
an update moves what a hook looks for, that part switches itself off and logs a line, which nobody sees. This
keeps the result of each install so a settings row (and the Tools menu) can say which parts are active.
Plain tables in, so it is unit tested with busted (tests/health_spec.lua).
--]]
local Health = { parts = {}, order = {}, header = nil }  -- header: a line of versions put first in the reports

--- Records a part. ok: true/false; detail: why it is off.
function Health.set(name, ok, detail)
    if Health.parts[name] == nil then Health.order[#Health.order + 1] = name end
    Health.parts[name] = { ok = ok == true, detail = detail and tostring(detail) or nil }
end

--- { { name =, ok =, detail = }, ... } in the order installed.
function Health.list()
    local out = {}
    for _i, name in ipairs(Health.order) do
        local p = Health.parts[name]
        out[#out + 1] = { name = name, ok = p.ok, detail = p.detail }
    end
    return out
end

--- Active count, total, and the names that are off.
function Health.counts()
    local active, off = 0, {}
    for _i, name in ipairs(Health.order) do
        if Health.parts[name].ok then active = active + 1 else off[#off + 1] = name end
    end
    return active, #Health.order, off
end

function Health.summary()
    local active, total = Health.counts()
    if total == 0 then return "no parts reported yet" end
    return active .. " of " .. total .. " parts active"
end

--- A short report for a dialog with room for a few lines: the parts that are off, or that all are on.
local function withHeader(text)
    return Health.header and (Health.header .. "\n\n" .. text) or text
end

function Health.report()
    local active, total, off = Health.counts()
    if total == 0 then return "No parts reported yet." end
    if #off == 0 then return withHeader("All " .. total .. " parts are active.") end
    local lines = {}
    for _i, name in ipairs(off) do
        local detail = Health.parts[name].detail
        lines[#lines + 1] = "OFF  " .. name .. (detail and (" (" .. detail .. ")") or "")
    end
    lines[#lines + 1] = "The other " .. active .. " are active."
    return withHeader(table.concat(lines, "\n"))
end

--- One line per part, for a message with room (the Tools menu).
function Health.fullReport()
    local lines = {}
    for _i, p in ipairs(Health.list()) do
        lines[#lines + 1] = (p.ok and "On   " or "OFF  ") .. p.name .. ((not p.ok and p.detail) and (" (" .. p.detail .. ")") or "")
    end
    return withHeader(table.concat(lines, "\n"))
end

return Health
