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

function Queue.clear(account)
    local s = settings()
    if s.queue then s.queue[account] = nil end
    save()
end

--- Forgets every account's queue ("Clear library copy").
function Queue.clearAll()
    settings().queue = nil
    save()
end

return Queue
