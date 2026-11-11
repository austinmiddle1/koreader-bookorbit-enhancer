--[[--
Fills the details store after the library copy (enhancer_prefetch.lua): one request per new or changed
book, five to a subprocess, at most `limit` books per run (nil: all). Spec: docs/spec/book-details-and-queue.md.
--]]
local Catalog = require("enhancer_catalog")
local Details = require("enhancer_details")
local Plan = require("enhancer_details_plan")
local logger = require("logger")

local Sync = {}

local BATCH = 5
Sync.PER_SYNC = 150

--- Returns { fetched =, failed =, left = } ; opts: account, alive(), limit (nil: all), progress().
function Sync.run(client, opts)
    local result = { fetched = 0, failed = 0, left = 0 }
    if not Catalog.belongsTo(opts.account) then return result end
    local versions = Catalog.versions()
    if not versions then return result end
    local alive = opts.alive or function() return true end
    if not Details.claim(opts.account) then return result end

    local present = {}
    for _i, book in ipairs(versions) do present[book.id] = true end
    Details.prune(present)

    local todo = Plan.pending(versions, Details.have())
    local wanted = opts.limit and math.min(opts.limit, #todo) or #todo
    result.left = #todo
    local updated = {}
    for _i, book in ipairs(versions) do updated[book.id] = book.updatedAt end

    local index = 1
    while index <= wanted and alive() do
        local ids = {}
        for i = index, math.min(index + BATCH - 1, wanted) do ids[#ids + 1] = todo[i] end
        index = index + BATCH
        if opts.progress then opts.progress{ phase = "details", done = result.fetched, total = wanted } end
        local completed, outcome = client:runInSubprocess(function()
            local out = {}
            for _i, id in ipairs(ids) do
                local body, err = client:catalogBook(id)
                out[#out + 1] = (type(body) == "table" and not err) and body or false
            end
            return out
        end)
        if not completed then break end
        local bodies = (outcome and type(outcome.body) == "table") and outcome.body or {}
        local rows = {}
        for i, id in ipairs(ids) do
            local body = bodies[i]
            if type(body) == "table" then
                rows[#rows + 1] = { id = id, updatedAt = updated[id], detail = Plan.strip(body) }
            else
                result.failed = result.failed + 1
            end
        end
        result.fetched = result.fetched + Details.put(rows)
    end
    result.left = math.max(0, #todo - result.fetched)
    Details.close()
    logger.info("[enhancer] details: fetched", result.fetched, "failed", result.failed, "left", result.left)
    return result
end

return Sync
