--[[--
The local catalog's request planner and response shaper. Pure Lua (tests/catalog_plan_spec.lua):
no SQLite, no KOReader modules. Spec: docs/spec/local-catalog.md.

`books(query)` / `section(name, params)` turn the request BookOrbit's list screens would send the
server into a plain spec (filters, sort, window), or nil when the catalog can't answer it (the caller
then falls through to the old saved pages). `shapeBooks` / `shapeSection` turn rows from the store
back into the body the server would have sent, field for field.
--]]
local Text = require("enhancer_catalog_text")

local Plan = {}

-- Read-status buckets, as the server groups them (opds-book.service.ts READ_STATUS_BUCKETS).
local READ_BUCKET = {
    reading = "reading", rereading = "reading", on_hold = "reading",
    read = "finished", skimmed = "finished", abandoned = "finished",
}

--- "reading", "finished" or "unread" for a stored read status.
function Plan.readBucket(status)
    return READ_BUCKET[type(status) == "string" and status or ""] or "unread"
end

local SORTS = { title = true, author = true, series = true, recently_added = true, recently_updated = true, recently_read = true }
local NATURAL = { title = "asc", author = "asc", series = "asc", recently_added = "desc", recently_updated = "desc", recently_read = "desc" }
-- Filters the catalog doesn't store: a request using one is not answered locally.
local UNSUPPORTED = { "libraryId", "collectionId", "smartScopeId" }

local function trimmed(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s ~= "" and s or nil
end

local function truthy(v)
    return v == true or v == 1 or v == "1" or v == "true"
end

local function idList(value)
    if value == nil then return nil end
    local out, seen = {}, {}
    local function add(v)
        local n = tonumber(v)
        if n and n == math.floor(n) and n > 0 and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
        end
    end
    if type(value) == "table" then
        for _i, v in ipairs(value) do add(v) end
    else
        for part in tostring(value):gmatch("[^,]+") do add(part) end
    end
    return out
end

-- The window of a request: where it starts, how many, and whether it paged by offset.
local function window(params, default_size)
    local size = tonumber(params.size) or default_size
    local offset = tonumber(params.offset)
    local by_offset = offset ~= nil
    if not by_offset then offset = ((tonumber(params.page) or 1) - 1) * size end
    return { size = size, offset = offset, by_offset = by_offset, page = math.floor(offset / size) + 1 }
end

--- The spec for a books request, or nil and the reason it isn't answered locally.
function Plan.books(query)
    for _i, key in ipairs(UNSUPPORTED) do
        if query[key] ~= nil then return nil, key end
    end
    local sort = query.sort or "recently_added"
    if not SORTS[sort] then return nil, "sort" end
    local w = window(query, 20)
    if w.size < 1 then return nil, "size" end

    local filters = {}
    if query.seriesId ~= nil then filters.series_id = tonumber(query.seriesId) end
    if trimmed(query.series) then filters.series_name = query.series end
    if trimmed(query.author) then filters.author = query.author end
    if query.readStatus ~= nil then filters.read = query.readStatus end
    local format = trimmed(query.format)
    if format then filters.format = format:lower() end
    filters.ids = idList(query.ids)
    local q = Text.fold(trimmed(query.q) or "")
    if q ~= "" then filters.q = q end

    return {
        sort = sort,
        desc = (query.order or NATURAL[sort]) == "desc",
        size = w.size, offset = w.offset, page = w.page, by_offset = w.by_offset,
        filters = filters,
        buckets = truthy(query.buckets) and (sort == "title" or sort == "author"),
        series_summary = filters.series_id ~= nil or filters.series_name ~= nil,
    }
end

--- The body for a books spec. rows: the page's items, in order. total: the whole filtered set.
--- extras: { buckets =, counts = { total=, reading=, finished= } (the set without the read filter) }.
function Plan.shapeBooks(spec, rows, total, extras)
    extras = extras or {}
    local body = { items = rows, total = total, page = spec.page, size = spec.size }
    if spec.by_offset then
        body.offset = spec.offset
        body.hasNext = spec.offset + spec.size < total
        body.hasPrevious = spec.offset > 0
    else
        body.hasNext = spec.page * spec.size < total
        body.hasPrevious = spec.page > 1
    end
    if spec.series_summary and extras.counts then
        local c = extras.counts
        local read = spec.filters.read
        local shown = c.total
        if read == "reading" then shown = c.reading
        elseif read == "finished" then shown = c.finished
        elseif read == "unread" then shown = c.total - c.reading - c.finished end
        body.seriesSummary = { total = shown, finished = c.finished, reading = c.reading }
    end
    if spec.buckets and extras.buckets then body.buckets = extras.buckets end
    return body
end

--- The spec for a Series / Authors list request, or nil when it isn't answered locally (no page
--- size means an older server's request; the "books" sort and the reading/finished filters aren't stored).
function Plan.section(section, params)
    if section ~= "series" and section ~= "authors" then return nil, "section" end
    params = params or {}
    if params.filter ~= nil then return nil, "filter" end
    local sort = params.sort or "name"
    if sort ~= "name" and sort ~= "name_desc" then return nil, "sort" end
    if tonumber(params.size) == nil then return nil, "size" end
    local w = window(params, tonumber(params.size))
    local q = trimmed(params.q)
    return {
        section = section, sort = sort, desc = sort == "name_desc",
        size = w.size, offset = w.offset, page = w.page, by_offset = w.by_offset,
        q = q and Text.fold(q) or nil, q_text = q,
    }
end

--- The body for a list spec. entries: the page's entries, in order. buckets: the A-Z jump offsets.
function Plan.shapeSection(spec, entries, total, buckets)
    local body = {
        section = spec.section, items = entries, page = spec.page, total = total, size = spec.size,
        sort = spec.sort, query = spec.q_text,
    }
    if spec.by_offset then
        body.offset = spec.offset
        body.hasNext = spec.offset + spec.size < total
        body.hasPrevious = spec.offset > 0
    else
        body.hasNext = spec.page * spec.size < total
        body.hasPrevious = spec.page > 1
    end
    if buckets then body.buckets = buckets end
    return body
end

--- Where each letter starts in a ranked list. letters: the letter of each entry in order (a string
--- per entry); returns { { key =, index = }, ... } in order of first appearance (0-based index).
function Plan.bucketsOf(letters)
    local out, seen = {}, {}
    for i, letter in ipairs(letters) do
        if not seen[letter] then
            seen[letter] = true
            out[#out + 1] = { key = letter, index = i - 1 }
        end
    end
    return out
end

--- The letter of the entry at `rank` given a walk's bucket list (letter starts, ascending): the
--- last bucket whose start is at or before it.
function Plan.letterAt(buckets, rank)
    local letter = "#"
    for _i, b in ipairs(buckets) do
        if b.index <= rank then letter = b.key else break end
    end
    return letter
end

return Plan
