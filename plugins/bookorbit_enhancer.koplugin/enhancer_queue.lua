--[[--
The download queue, kept in the plugin's settings per account (G_reader_settings), so a queue made for one
server or user is never run for another. The rules (limits, retry schedule) are in enhancer_queue_plan.lua.
Spec: docs/spec/book-details-and-queue.md.
--]]
local Config = require("enhancer_config")
local Plan = require("enhancer_queue_plan")

local Queue = { Plan = Plan }

local function settings() return Config.store(G_reader_settings) end

-- The account's list (created on first use).
local function list(account)
    local s = settings()
    s.queue = type(s.queue) == "table" and s.queue or {}
    s.queue[account] = type(s.queue[account]) == "table" and s.queue[account] or {}
    return s.queue[account]
end

local function save() G_reader_settings:flush() end
Queue.save = save

function Queue.list(account) return list(account) end
function Queue.has(account, id) return Plan.has(list(account), id) end
function Queue.count(account) return #list(account) end

--- Queues a book: entry { id, title, authors, fileId, format, bytes }. False if it is queued already.
function Queue.add(account, entry)
    local added = Plan.add(list(account), entry, os.time())
    if added then save() end
    return added
end

function Queue.remove(account, id)
    local removed = Plan.remove(list(account), id)
    if removed then save() end
    return removed
end

-- Read-status changes made offline, sent on the next sync: { [book_id] = status } per account, the last
-- change to a book wins.
local function statuses(account)
    local s = settings()
    s.pending_status = type(s.pending_status) == "table" and s.pending_status or {}
    s.pending_status[account] = type(s.pending_status[account]) == "table" and s.pending_status[account] or {}
    return s.pending_status[account]
end

function Queue.setStatus(account, book_id, status)
    statuses(account)[tostring(book_id)] = status
    save()
end

--- { [book_id (string)] = status } (the table itself: do not keep it across a flush).
function Queue.pendingStatuses(account) return statuses(account) end

function Queue.clearStatus(account, book_id, status)
    local map = statuses(account)
    -- Only if it is still the change that was sent (the person may have changed it again meanwhile).
    if map[tostring(book_id)] == status then
        map[tostring(book_id)] = nil
        save()
    end
end

-- Star ratings made offline, sent on the next sync: { [book_id] = 1..5, or 0 for "clear it" } per account.
local function ratings(account)
    local s = settings()
    s.pending_rating = type(s.pending_rating) == "table" and s.pending_rating or {}
    s.pending_rating[account] = type(s.pending_rating[account]) == "table" and s.pending_rating[account] or {}
    return s.pending_rating[account]
end

function Queue.setRating(account, book_id, rating)
    ratings(account)[tostring(book_id)] = rating or 0
    save()
end

function Queue.pendingRatings(account) return ratings(account) end

function Queue.clearRating(account, book_id, rating)
    local map = ratings(account)
    if map[tostring(book_id)] == (rating or 0) then
        map[tostring(book_id)] = nil
        save()
    end
end

--- How many offline changes (statuses and ratings) wait for the next sync.
function Queue.pendingCount(account)
    local n = 0
    for _k in pairs(statuses(account)) do n = n + 1 end
    for _k in pairs(ratings(account)) do n = n + 1 end
    return n
end

function Queue.clear(account)
    local s = settings()
    if s.queue then s.queue[account] = nil end
    save()
end

--- Forgets every account's queue ("Clear library copy").
function Queue.clearAll()
    settings().queue = nil
    settings().pending_status = nil
    settings().pending_rating = nil
    save()
end

return Queue
