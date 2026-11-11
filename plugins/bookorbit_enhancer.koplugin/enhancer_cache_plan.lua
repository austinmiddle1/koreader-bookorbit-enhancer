--[[--
Deciding which covers to download and what to remove. Pure Lua, no KOReader
modules (tests/cache_plan_spec.lua). The cover key matches BookOrbit's own, so
files we download are the ones its catalog looks for.
--]]
local Plan = {
    FULL_SCAN_PAGES = 500,        -- pages of 100 books a full scan may walk (it stops early once it has enough)
    RESCAN_AFTER = 24 * 60 * 60,  -- after a clean full scan, look at page 1 only for this long
    BATTERY_MIN = 30,             -- no covers below this, unless charging
}

--- "<book id>_<digits of updatedAt>", or nil for a book we can't key. Same rule as
--- BookOrbit's catalog thumbnails (cache/bookorbit/<key>.jpg).
function Plan.coverKey(book)
    if type(book) ~= "table" then return nil end
    local id = book.id
    if type(id) ~= "number" or id ~= math.floor(id) or id < 1 or id > 2147483647 then return nil end
    local token = "0"
    if book.updatedAt then
        token = tostring(book.updatedAt):gsub("%D", "")
        if #token > 32 then token = token:sub(1, 16) .. token:sub(-16) end
        if token == "" then token = "0" end
    end
    return string.format("%.0f", id) .. "_" .. token
end

--- The first `quota` books (in the order given) that have a cover and whose cover
--- isn't on disk. exists(key) says whether a file is there; failed is a set of keys
--- that failed to download. Returns { { id =, key = }, ... }.
function Plan.pickMissing(candidates, exists, failed, quota)
    local out, seen = {}, {}
    for _i, book in ipairs(candidates) do
        if #out >= quota then break end
        local key = book.hasCover and Plan.coverKey(book) or nil
        if key and not seen[key] then
            seen[key] = true
            if not exists(key) and not (failed and failed[key]) then
                out[#out + 1] = { id = book.id, key = key }
            end
        end
    end
    return out
end

-- Is the digit string `a` a later version than `b`? (Same length: compare as text; else longer wins.)
local function newer(a, b)
    if #a ~= #b then return #a > #b end
    return a > b
end

--- File names of old cover versions to delete. BookOrbit names a cover "<id>_<updatedAt digits>.jpg"
--- (author portraits "a<id>_..."), so when a book changes on the server its new cover is a new file
--- and the old one is never removed; each takes a slot in the cache limit. Keeps the newest file for
--- each id. Names that don't look like covers are left alone.
function Plan.staleCovers(names)
    local keep, parsed = {}, {}
    for _i, name in ipairs(names) do
        local prefix, id, token = name:match("^(a?)(%d+)_(%d+)%.jpg$")
        if id then
            local key = prefix .. id
            parsed[#parsed + 1] = { key = key, name = name }
            if not keep[key] or newer(token, keep[key].token) then keep[key] = { token = token, name = name } end
        end
    end
    local out = {}
    for _i, p in ipairs(parsed) do
        if keep[p.key].name ~= p.name then out[#out + 1] = p.name end
    end
    return out
end

--- How many more files fit under the limit.
function Plan.room(limit, have)
    return math.max(0, limit - have)
end

--- The paths to remove so at most `limit` files remain: the oldest first.
--- files: { { path =, mtime = }, ... }.
function Plan.excess(files, limit)
    if #files <= limit then return {} end
    local sorted = {}
    for i, f in ipairs(files) do sorted[i] = f end
    table.sort(sorted, function(a, b) return (a.mtime or 0) < (b.mtime or 0) end)
    local out = {}
    for i = 1, #files - limit do out[i] = sorted[i].path end
    return out
end

--- How many pages of the library to look at: all of them, or just the first once a
--- full scan found nothing missing (state.clean_at) less than a day ago.
function Plan.scanPages(state, now)
    if state and state.clean_at and now - state.clean_at < Plan.RESCAN_AFTER then return 1 end
    return Plan.FULL_SCAN_PAGES
end

--- The new `clean_at` after a run: set when a full scan found nothing missing,
--- cleared when something was missing, otherwise unchanged.
function Plan.nextCleanAt(old, scanned_all, missing, now)
    if missing > 0 then return nil end
    if scanned_all then return now end
    return old
end

--- Covers cost battery and Wi-Fi time: skip when low and not charging.
function Plan.allowPrefetch(battery, charging)
    if battery == nil or charging then return true end
    return battery >= Plan.BATTERY_MIN
end

return Plan
