--[[--
Add, delete, move and rename for the home board's list of pages. Pure Lua
(tests/page_ops_spec.lua). A page here is { id = "...", items = {...}, hidden = {...} };
names live in a separate map { [id] = name } because BookOrbit's page entries
only carry an id.
--]]
local Ops = { MIN = 1, MAX = 8, NAME_MAX = 14 }  -- NAME_MAX is characters; the name shares the edit footer with the dots

-- A new id that no page uses and no name map holds. counter: the last number
-- handed out (kept in settings so an id isn't reused after a delete).
function Ops.newId(pages, names, counter)
    local taken = {}
    for _i, p in ipairs(pages) do taken[p.id] = true end
    for id in pairs(names or {}) do taken[id] = true end
    local n = counter or 0
    local id
    repeat
        n = n + 1
        id = "p" .. n
    until not taken[id]
    return id, n
end

--- Inserts `page` after position `after` (default: the end). Returns the new
--- index, or nil and a reason ("max").
function Ops.add(pages, page, after)
    if #pages >= Ops.MAX then return nil, "max" end
    local at = math.max(0, math.min(after or #pages, #pages)) + 1
    table.insert(pages, at, page)
    return at
end

--- Removes the page at `index`. Returns the index to show next, or nil and "min".
function Ops.delete(pages, index)
    if #pages <= Ops.MIN or not pages[index] then return nil, "min" end
    table.remove(pages, index)
    return math.min(index, #pages)
end

--- Swaps with the neighbour (delta -1 or +1). Returns the page's new index, or
--- nil and "edge".
function Ops.move(pages, index, delta)
    local to = index + delta
    if not pages[index] or to < 1 or to > #pages then return nil, "edge" end
    pages[index], pages[to] = pages[to], pages[index]
    return to
end

--- Sets or clears (empty text) a page's name. Names are trimmed and capped.
function Ops.rename(names, id, text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    -- Count characters, not bytes: don't cut a multi-byte character in half.
    local chars, n = {}, 0
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        n = n + 1
        if n > Ops.NAME_MAX then break end
        chars[n] = ch
    end
    text = table.concat(chars)
    if text == "" then names[id] = nil else names[id] = text end
    return names[id]
end

--- The name map without entries for ids that no longer exist.
function Ops.prune(names, pages)
    local alive = {}
    for _i, p in ipairs(pages) do alive[p.id] = true end
    local out = {}
    for id, name in pairs(names or {}) do
        if alive[id] then out[id] = name end
    end
    return out
end

return Ops
