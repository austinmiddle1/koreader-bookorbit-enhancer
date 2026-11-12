--[[--
Queues the download of a book request that has just been fulfilled, during the background sync (spec:
docs/spec/book-requests.md). Looks at the signed-in user's requests; one that became available and matched a library
book goes on the download queue, which the same sync then runs. Each request is dealt with once (a book you remove
from the queue or the Kobo is not queued again), and the first look only notes what is already available.
Runs inside the prefetch's Trapper coroutine. The decisions are in enhancer_requests_plan.lua.
--]]
local Api = require("enhancer_requests_api")
local Config = require("enhancer_config")
local Plan = require("enhancer_requests_plan")
local Queue = require("enhancer_queue")
local logger = require("logger")

local Run = {}

local function handledFor(account)
    local s = Config.store(G_reader_settings)
    s.requests_queued = type(s.requests_queued) == "table" and s.requests_queued or {}
    return s.requests_queued, s.requests_queued[account]
end

--- Queues the fulfilled requests; returns how many books were queued (0 when signed out or switched off).
function Run.run(client, bo)
    if not Config.get(Config.store(G_reader_settings), "requests_auto_queue") then return 0 end
    if not Api.signedIn(client) then return 0 end
    local body = Api.get(client, "/book-requests", { limit = 50, sortBy = "createdAt", sortDir = "desc" })
    if type(body) ~= "table" or type(body.items) ~= "table" then return 0 end
    local account = tostring(client.server_url) .. "|" .. tostring(client.username)
    local all, handled = handledFor(account)
    local first_run = handled == nil
    handled = handled or {}
    local queue, mark = Plan.fulfilled(body.items, handled, first_run, Api.username(client))
    local catalog = bo and bo.catalog_browser
    local queued = 0
    for _i, book in ipairs(queue) do
        local on_device = catalog and catalog.onDeviceBookPath and catalog:onDeviceBookPath({ id = book.book })
        if not on_device and Queue.add(account, { id = book.book, title = book.title, authors = book.authors }) then
            queued = queued + 1
            logger.info("[enhancer] requests: queued fulfilled request", book.request, "book", book.book)
        end
    end
    for _i, id in ipairs(mark) do handled[id] = true end
    all[account] = handled
    G_reader_settings:flush()
    return queued
end

return Run
