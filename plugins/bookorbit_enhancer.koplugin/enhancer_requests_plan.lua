--[[--
The pure parts of the book-request screens (spec: docs/spec/book-requests.md): status wording, the server-sent
events of a book search, and the request payload built from a search result. Plain tables and strings, unit
tested with busted (tests/requests_plan_spec.lua).
--]]
local Plan = {}

-- ---------------------------------------------------------------- statuses
-- The server's eleven statuses (packages/types book-request.ts): label, icon, and whether the request is still open.
local STATUS = {
    pending = { "Waiting for approval", "clock", true },
    approved = { "Approved", "check", true },
    searching = { "Searching", "search", true },
    grabbed = { "Found, starting", "download", true },
    downloading = { "Downloading", "download", true },
    importing = { "Importing", "refresh-cw", true },
    needs_review = { "Needs review", "info", true },
    available = { "Available", "circle-check", false },
    rejected = { "Rejected", "x", false },
    cancelled = { "Cancelled", "x", false },
    failed = { "Failed", "triangle-alert", false },
}

--- The status in words ("Downloading 42%" with a progress percent while it downloads).
function Plan.statusLabel(status, percent)
    local row = STATUS[status]
    local label = row and row[1] or tostring(status or "?")
    if status == "downloading" and type(percent) == "number" and percent > 0 then
        label = label .. " " .. math.floor(percent) .. "%"
    end
    return label
end

function Plan.statusIcon(status)
    local row = STATUS[status]
    return row and row[2] or "info"
end

--- True while the request can still change (and so can be cancelled).
function Plan.isOpen(status)
    local row = STATUS[status]
    return row ~= nil and row[3] == true
end

-- ---------------------------------------------------------------- search events
--- The events of a server-sent stream: { { event = "provider-status" | nil, data = "<text>" }, ... }. Handles
--- \r\n, comment lines, multi-line data and a last event with no blank line after it.
function Plan.parseSse(text)
    local events = {}
    local current
    local function flush()
        if current and current.data ~= nil then events[#events + 1] = current end
        current = nil
    end
    text = (text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        if line == "" then
            flush()
        elseif line:sub(1, 1) ~= ":" then
            local field, value = line:match("^([^:]+):%s?(.*)$")
            if field then
                current = current or {}
                if field == "data" then
                    current.data = current.data and (current.data .. "\n" .. value) or value
                elseif field == "event" then
                    current.event = value
                end
            end
        end
    end
    flush()
    return events
end

local function cleanString(value, max)
    if type(value) ~= "string" then return nil end
    value = value:gsub("^%s+", ""):gsub("%s+$", "")
    if value == "" then return nil end
    if #value > max then value = value:sub(1, max) end
    return value
end

--- A search result's key for telling duplicates apart (the same work from several providers).
local function workKey(candidate)
    local isbn = cleanString(candidate.isbn13, 20)
    if isbn then return "isbn:" .. isbn end
    local title = (candidate.title or candidate.displayTitle or ""):lower():gsub("%s+", " ")
    local author = type(candidate.authors) == "table" and tostring(candidate.authors[1] or ""):lower() or ""
    return "work:" .. title .. "|" .. author
end

--- The distinct books in a search's events, in the order found: provider-status events are skipped, results
--- without a title dropped, the same work from two providers shown once (the one with a cover and a
--- description wins). decode(text) turns an event's JSON into a table.
function Plan.candidates(events, decode, limit)
    local out, index = {}, {}
    local function richness(c) return (c.coverUrl and 1 or 0) + (c.description and 1 or 0) + (c.isbn13 and 1 or 0) end
    for _i, event in ipairs(events) do
        if event.event ~= "provider-status" then
            local ok, candidate = pcall(decode, event.data)
            if ok and type(candidate) == "table" and (candidate.title or candidate.displayTitle) then
                local key = workKey(candidate)
                if index[key] then
                    if richness(candidate) > richness(out[index[key]]) then out[index[key]] = candidate end
                else
                    out[#out + 1] = candidate
                    index[key] = #out
                end
            end
        end
    end
    if limit and #out > limit then
        for i = #out, limit + 1, -1 do out[i] = nil end
    end
    return out
end

-- ---------------------------------------------------------------- the request
local function integerIn(value, low, high)
    if type(value) ~= "number" or value ~= math.floor(value) or value < low or value > high then return nil end
    return value
end

--- The body of POST /book-requests for a search result. The server refuses unknown fields and bad types, so every
--- field is mapped and checked here; nothing is passed through.
function Plan.payload(candidate, media_kind)
    -- Providers send the series position as a string ("2") as often as a number.
    local series_index = candidate.seriesIndex
    if type(series_index) == "string" and series_index:match("^%d+$") then series_index = tonumber(series_index) end
    local body = {
        title = cleanString(candidate.title or candidate.displayTitle, 500),
        mediaKind = media_kind or "ebook",
        subtitle = cleanString(candidate.subtitle, 500),
        seriesName = cleanString(candidate.seriesName, 500),
        seriesIndex = integerIn(series_index, 0, 1000000),
        isbn10 = cleanString(candidate.isbn10, 20),
        isbn13 = cleanString(candidate.isbn13, 20),
        publishedYear = integerIn(candidate.publishedYear, 0, 9999),
        language = cleanString(candidate.language, 20),
        providerKey = cleanString(candidate.provider, 50),
        providerId = cleanString(candidate.providerId, 255),
    }
    local cover = cleanString(candidate.coverUrl, 2048)
    if cover and cover:match("^https?://") then body.coverUrl = cover end
    if type(candidate.authors) == "table" then
        local authors = {}
        for _i, name in ipairs(candidate.authors) do
            local clean = cleanString(name, 255)
            if clean and #authors < 50 then authors[#authors + 1] = clean end
        end
        if #authors > 0 then body.authors = authors end
    end
    return body
end

--- One item of POST /book-requests/availability for a search result.
function Plan.availabilityQuery(candidate, media_kind)
    return {
        title = cleanString(candidate.title or candidate.displayTitle, 500) or "",
        mediaKind = media_kind or "ebook",
        author = type(candidate.authors) == "table" and cleanString(candidate.authors[1], 255) or nil,
        isbn13 = cleanString(candidate.isbn13, 20),
        providerKey = cleanString(candidate.provider, 50),
        providerId = cleanString(candidate.providerId, 255),
    }
end

--- "Stephen King · 2011 · EBOOK" style second line for a search result.
function Plan.candidateLine(candidate)
    local parts = {}
    if type(candidate.authors) == "table" and #candidate.authors > 0 then parts[#parts + 1] = table.concat(candidate.authors, ", ", 1, math.min(#candidate.authors, 2)) end
    if candidate.publishedYear then parts[#parts + 1] = tostring(candidate.publishedYear) end
    if candidate.seriesName then
        parts[#parts + 1] = candidate.seriesName
    end
    return table.concat(parts, " · ")
end

return Plan
