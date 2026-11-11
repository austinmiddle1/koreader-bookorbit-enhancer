--[[--
Read-status changes made offline (Mark as read, Want to read, ...): sent to the server by the background sync
and kept visible in the library copy meanwhile. Spec: docs/spec/book-details-and-queue.md.

The sync replaces the library copy with the server's, so changes still waiting are sent before it and
written into the new copy after it.
--]]
local Queue = require("enhancer_queue")
local Store = require("enhancer_catalog_store")
local logger = require("logger")

local Sync = {}

local function snapshot(account)
    local list = {}
    for id, status in pairs(Queue.pendingStatuses(account)) do list[#list + 1] = { id = tonumber(id), status = status } end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- Sends the waiting changes. Returns { sent =, failed = }. alive(): is the sync still going.
function Sync.flush(client, account, alive)
    local out = { sent = 0, failed = 0 }
    for _i, change in ipairs(snapshot(account)) do
        if alive and not alive() then break end
        local completed, result = client:runInSubprocess(function() return client:catalogSetReadStatus(change.id, change.status) end)
        if not completed then break end
        local err = result and result.err
        if result and type(result.body) == "table" and not err then
            Queue.clearStatus(account, change.id, change.status)
            out.sent = out.sent + 1
        elseif err == 404 then
            Queue.clearStatus(account, change.id, change.status)  -- the book is gone from the server
        else
            out.failed = out.failed + 1
            logger.warn("[enhancer] status: book", change.id, "not sent:", err or "failed")
        end
    end
    local ratings = {}
    for id, rating in pairs(Queue.pendingRatings(account)) do ratings[#ratings + 1] = { id = tonumber(id), rating = rating } end
    table.sort(ratings, function(a, b) return a.id < b.id end)
    for _i, change in ipairs(ratings) do
        if alive and not alive() then break end
        local value = change.rating > 0 and change.rating or nil
        local completed, result = client:runInSubprocess(function() return client:catalogSetRating(change.id, value) end)
        if not completed then break end
        local err = result and result.err
        if (result and type(result.body) == "table" and not err) or err == 404 then
            Queue.clearRating(account, change.id, value)
            -- The stored page keeps the new rating (the server may not bump the book's updatedAt for it).
            pcall(function()
                local Details = require("enhancer_details")
                Details.update(change.id, function(detail) detail.rating = value end)
            end)
            out.sent = out.sent + 1
        else
            out.failed = out.failed + 1
            logger.warn("[enhancer] rating: book", change.id, "not sent:", err or "failed")
        end
    end
    if out.sent > 0 or out.failed > 0 then logger.info("[enhancer] status: sent", out.sent, "failed", out.failed) end
    return out
end

--- Writes the changes still waiting into the library copy (after a new copy replaced it).
function Sync.reapply(account)
    require("enhancer_catalog").close()
    local n = 0
    for _i, change in ipairs(snapshot(account)) do
        if Store.setReadStatus(change.id, change.status) then n = n + 1 end
    end
    return n
end

return Sync
