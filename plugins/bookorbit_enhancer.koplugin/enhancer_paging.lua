--[[--
Slices a locally built book list into the page a BookOrbit list asks for.
Pure Lua (tests/paging_spec.lua).
--]]
local Paging = {}

--- items: the whole list. query: { page, size, offset }. Returns a body shaped
--- like the server's catalogBooks answer.
function Paging.slice(items, query)
    local size = math.max(1, tonumber(query.size) or #items)
    local total = #items
    local offset = tonumber(query.offset)
    local page
    if offset then
        offset = math.max(0, math.min(offset, math.max(0, total - 1)))
        page = math.floor(offset / size) + 1
    else
        local pages = math.max(1, math.ceil(total / size))
        page = math.max(1, math.min(tonumber(query.page) or 1, pages))
        offset = (page - 1) * size
    end
    local out = {}
    for i = offset + 1, math.min(offset + size, total) do table.insert(out, items[i]) end
    return {
        items = out,
        total = total,
        page = page,
        size = size,
        offset = tonumber(query.offset) and offset or nil,
        hasNext = offset + size < total,
        hasPrevious = offset > 0,
    }
end

-- "12,5,40" -> { 12, 5, 40 }
function Paging.ids(csv)
    local ids = {}
    for id in tostring(csv or ""):gmatch("[^,%s]+") do
        table.insert(ids, tonumber(id) or id)
    end
    return ids
end

return Paging
