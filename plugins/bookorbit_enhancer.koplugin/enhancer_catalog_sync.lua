--[[--
Fills the local catalog: a cheap change probe, then (if the library changed, or it has been a day) a full
walk of the library in the three sorted orders, the Series and Authors lists and the shelves. Run inside
the background sync (enhancer_prefetch.lua) while Wi-Fi is up. Spec: docs/spec/local-catalog.md.

Network calls run in BookOrbit subprocesses; the database is only touched here in the main process. The
walk writes a new file and swaps it in only when complete (Store.create / Writer:finish), so a sync that
is cut short, or a deletion on the server, never leaves a half-updated catalog.
--]]
local Catalog = require("enhancer_catalog")
local Store = require("enhancer_catalog_store")
local logger = require("logger")

local Sync = {}

local PAGE = 100                  -- the most books a page may hold
local BATCH = 5                   -- pages per subprocess
local RELOOK_AFTER = 24 * 60 * 60 -- walk again after this long even if the probe sees no change
local PROGRESS_BOOKS = 100        -- the most recently read books refreshed on every sync

-- One request, in a subprocess. Returns the body, or nil and why.
local function fetch(client, call, ...)
    local args = { ... }
    local completed, result = client:runInSubprocess(function() return client[call](client, unpack(args)) end)
    if not completed then return nil, "cancelled" end
    if not result or type(result.body) ~= "table" or result.err then return nil, result and result.err or "failed" end
    return result.body
end

-- Several requests of the same call in one subprocess. Returns a list of bodies (false for a failed one).
local function fetchMany(client, call, list)
    local completed, result = client:runInSubprocess(function()
        local out = {}
        for i, args in ipairs(list) do
            local body, err = client[call](client, unpack(args))
            out[i] = (type(body) == "table" and not err) and body or false
        end
        return out
    end)
    if not completed then return nil, "cancelled" end
    return (result and type(result.body) == "table") and result.body or {}
end

-- ---------------------------------------------------------------- the walk
-- One sorted walk of every book. Returns the library size, or nil and why.
local function walkBooks(client, writer, sort, order, alive, progress)
    local first, err = fetch(client, "catalogBooks", { sort = sort, order = order, page = 1, size = PAGE,
        buckets = (sort == "author" and order == "asc") and 1 or nil })
    if not first then return nil, err end
    local total = tonumber(first.total) or 0
    writer:begin()
    writer:addBooks(sort, order, 0, first.items or {})
    writer:commitRows()
    local pages = math.ceil(total / PAGE)
    local page = 2
    while page <= pages do
        if not alive() then return nil, "cancelled" end
        local list, numbers = {}, {}
        for p = page, math.min(page + BATCH - 1, pages) do
            list[#list + 1] = { { sort = sort, order = order, page = p, size = PAGE } }
            numbers[#numbers + 1] = p
        end
        local bodies, many_err = fetchMany(client, "catalogBooks", list)
        if not bodies then return nil, many_err end
        writer:begin()
        for i, p in ipairs(numbers) do
            local body = bodies[i]
            if type(body) ~= "table" then writer:commitRows(); return nil, "page_failed" end
            writer:addBooks(sort, order, (p - 1) * PAGE, body.items or {})
        end
        writer:commitRows()
        page = page + BATCH
        if progress then progress() end
    end
    if sort == "author" and order == "asc" and first.buckets then writer:setLetters(sort, first.buckets) end
    return total
end

-- A Series / Authors list in name order, every page.
local function walkEntries(client, writer, section, alive)
    local page = 1
    while true do
        if not alive() then return false, "cancelled" end
        local body, err = fetch(client, "catalogSection", section, { size = PAGE, page = page })
        if not body then return false, err end
        writer:begin()
        writer:addEntries(section, (page - 1) * PAGE, body.items or {})
        writer:commitRows()
        if body.hasNext ~= true or page >= 1000 then return true end
        page = page + 1
    end
end

local function walkShelves(client, writer)
    for _i, section in ipairs({ "libraries", "collections", "smart-scopes" }) do
        local body = fetch(client, "catalogSection", section)
        if body then
            writer:begin()
            writer:addEntries(section, 0, body.items or {})
            writer:commitRows()
            writer:setMeta("shelf_" .. section, "1")
        end
    end
end

-- ---------------------------------------------------------------- progress refresh
-- The most recently read books, written into the current catalog: read status and progress change
-- without the book's own updatedAt changing, so the probe alone wouldn't notice them.
local function refreshProgress(client, alive)
    if not Catalog.available() or not alive() then return 0 end
    local body = fetch(client, "catalogBooks", { sort = "recently_read", order = "desc", page = 1, size = PROGRESS_BOOKS })
    if not body then return 0 end
    Catalog.close()
    local n = Store.updateProgress(body.items or {})
    logger.info("[enhancer] catalog: refreshed progress of", n, "books")
    return n
end

--- Brings the catalog up to date. opts: account ("server|user", required: the catalog answers only for
--- it), alive() (is the sync still going), force (walk even if nothing seems to have changed), progress(). Returns { walked =, books =, progress =, error = }.
function Sync.run(client, opts)
    opts = opts or {}
    assert(opts.account, "catalog sync needs the account")
    local alive = opts.alive or function() return true end
    local result = {}

    local probe, err = fetch(client, "catalogBooks", { sort = "recently_updated", order = "desc", page = 1, size = 1 })
    if not probe then
        result.error = err
        return result
    end
    local total = tonumber(probe.total) or 0
    local top = probe.items and probe.items[1] and probe.items[1].updatedAt or ""

    local unchanged = Catalog.belongsTo(opts.account) and Catalog.meta("total") == tostring(total) and Catalog.meta("top_updated_at") == top
        and (os.time() - (Catalog.syncedAt() or 0)) < RELOOK_AFTER
    if unchanged and not opts.force then
        result.progress = refreshProgress(client, alive)
        return result
    end

    logger.info("[enhancer] catalog: walking the library,", total, "books")
    local started = os.time()
    local writer = Store.create()
    local ok, walk_err = pcall(function()
        -- The server's own orders, stored as ranks (see Store: its descending orders aren't the ascending reversed).
        for _i, walk in ipairs({ { "title", "asc" }, { "author", "asc" }, { "author", "desc" }, { "series", "asc" }, { "series", "desc" } }) do
            local walked, why = walkBooks(client, writer, walk[1], walk[2], alive, opts.progress)
            if not walked then error(why or "walk failed", 0) end
            if walked ~= total then
                -- The library changed while we walked it; the next sync will walk again.
                error("changed_during_walk", 0)
            end
        end
        for _i, section in ipairs({ "series", "authors" }) do
            local done, why = walkEntries(client, writer, section, alive)
            if not done then error(why or "entries failed", 0) end
        end
        walkShelves(client, writer)
    end)
    if not ok then
        writer:abort()
        result.error = tostring(walk_err)
        logger.warn("[enhancer] catalog: walk stopped:", result.error)
        return result
    end
    Catalog.close()
    local swapped, swap_err = writer:finish({ total = total, top_updated_at = top, walked_at = os.time(), account = opts.account })
    if not swapped then
        result.error = tostring(swap_err)
        return result
    end
    result.walked, result.books = true, total
    logger.info("[enhancer] catalog: walked", total, "books in", os.time() - started, "s")
    return result
end

return Sync
