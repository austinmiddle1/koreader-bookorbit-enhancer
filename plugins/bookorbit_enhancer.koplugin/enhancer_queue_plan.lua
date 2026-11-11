--[[--
The pure parts of the download queue (spec: docs/spec/book-details-and-queue.md): adding and removing
entries, which are due and fit this sync's limits, and the retry schedule. Plain tables, unit tested
(tests/queue_plan_spec.lua). An entry: { id, title, authors, fileId, format, bytes, added, tries, retry_at }.
--]]
local Plan = {}

Plan.MAX_BOOKS = 3                       -- books per sync
Plan.MAX_BYTES = 150 * 1024 * 1024       -- bytes per sync (the first book may exceed it)
Plan.MAX_TRIES = 5
Plan.BACKOFF_HOURS = { 1, 4, 12, 24 }    -- wait after the 1st, 2nd, ... failure

function Plan.index(queue, id)
    for i, entry in ipairs(queue) do
        if entry.id == id then return i end
    end
    return nil
end

function Plan.has(queue, id) return Plan.index(queue, id) ~= nil end

--- Adds an entry (a new table list is not made: the queue is changed). False if the book is queued already.
function Plan.add(queue, entry, now)
    if Plan.has(queue, entry.id) then return false end
    queue[#queue + 1] = {
        id = entry.id, title = entry.title, authors = entry.authors, fileId = entry.fileId, format = entry.format,
        bytes = tonumber(entry.bytes) or 0, added = now, tries = 0, retry_at = 0,
    }
    return true
end

function Plan.remove(queue, id)
    local i = Plan.index(queue, id)
    if not i then return false end
    table.remove(queue, i)
    return true
end

--- The entries to download now, oldest first: due (retry_at passed), at most `max_books`, and within `max_bytes`
--- unless it is the first one. caps: { books =, bytes = } (defaults above).
function Plan.due(queue, now, caps)
    caps = caps or {}
    local max_books, max_bytes = caps.books or Plan.MAX_BOOKS, caps.bytes or Plan.MAX_BYTES
    local out, bytes = {}, 0
    for _i, entry in ipairs(queue) do
        if (entry.retry_at or 0) <= now then
            if #out >= max_books then break end
            if #out > 0 and bytes + (entry.bytes or 0) > max_bytes then break end
            out[#out + 1] = entry
            bytes = bytes + (entry.bytes or 0)
        end
    end
    return out
end

--- After a failed try: the entry with its next attempt time, or nil to drop it (the book is gone from the server
--- (gone = true) or it failed MAX_TRIES times).
function Plan.failed(entry, now, gone)
    if gone then return nil end
    local tries = (entry.tries or 0) + 1
    if tries >= Plan.MAX_TRIES then return nil end
    local hours = Plan.BACKOFF_HOURS[math.min(tries, #Plan.BACKOFF_HOURS)]
    entry.tries = tries
    entry.retry_at = now + hours * 3600
    return entry
end

--- { count =, bytes = } of the queue.
function Plan.summary(queue)
    local bytes = 0
    for _i, entry in ipairs(queue) do bytes = bytes + (entry.bytes or 0) end
    return { count = #queue, bytes = bytes }
end

return Plan
