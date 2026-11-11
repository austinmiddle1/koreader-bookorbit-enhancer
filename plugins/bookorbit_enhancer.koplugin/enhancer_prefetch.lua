--[[--
Background cover download, run by enhancer_wifisync after a sync while the
Wi-Fi is up. Spec: docs/spec/offline-cache-and-settings.md.

Asks the server for books in priority order (on this device, reading, recently
added), picks the covers that aren't on disk within a quota, and downloads them
with BookOrbit's own call into BookOrbit's own cover cache, under the same file
names, so its catalog finds them. Every network step runs in a BookOrbit
subprocess; nothing here blocks the screen.
--]]
local Config = require("enhancer_config")
local Plan = require("enhancer_cache_plan")
local Tools = require("enhancer_cache_tools")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Prefetch = { failed = {} }  -- cover key -> time it failed: not retried every sync, but not forever
local FAILED_FOR = 24 * 60 * 60

local BATCH = 10                  -- covers per subprocess, so a suspend can stop between batches
local ON_DEVICE_CHUNK = 50        -- ids per request
local ON_DEVICE_CHUNKS = 2
local PAGE_SIZE = 100
local MAX_BYTES = 4 * 1024 * 1024 -- BookOrbit's own per-cover limit
local SECTION_FETCHES = 40        -- list pages (Series, Authors, Shelves) per sync
local ENTRY_FETCHES = 100         -- series' and authors' book lists per sync
local LISTS_MARGIN = 10           -- saved-list slots left free under the limit

local function fetchBooks(client, query)
    local completed, result = client:runInSubprocess(function() return client:catalogBooks(query) end)
    if not completed then return nil, "cancelled" end
    if not result or type(result.body) ~= "table" or result.err then
        return nil, result and result.err or "failed"
    end
    return result.body
end

local function onDeviceIds()
    local ok, maps = pcall(function() return require("bookorbit_state_manager").onDeviceMaps() end)
    if not ok or type(maps) ~= "table" or type(maps.byBookId) ~= "table" then return {} end
    local ids = {}
    for id in pairs(maps.byBookId) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

local function run(bo, opts)
    local client = bo:newClient()
    -- Without a subprocess the download would run on the UI thread and freeze the screen.
    if not client:canForkSubprocess() then return { skipped = "no_fork" } end

    local dir = Tools.coverDir()
    util.makePath(dir .. "/tmp")
    local settings = Config.store(G_reader_settings)
    local result = { downloaded = 0, failed = 0 }

    -- BookOrbit drops the oldest saved list past "Saved lists to keep", so leave some room
    -- rather than fetch pages it would immediately prune.
    local lists_room = opts.lists_max - Tools.stats().lists - LISTS_MARGIN
    -- "Download everything" ignores the per-sync batch sizes and refetches what is already saved.
    local section_budget = opts.everything and math.huge or SECTION_FETCHES
    local entry_budget = opts.everything and math.huge or ENTRY_FETCHES
    if lists_room > 0 then
        local ok_lists, counts = pcall(function()
            return require("enhancer_prefetch_lists").run(bo, client, settings,
                function() return not opts.is_alive or opts.is_alive() end,
                { sections = math.min(section_budget, lists_room), entries = math.min(entry_budget, lists_room),
                  force = opts.everything, progress = function(n) if opts.progress then opts.progress{ phase = "lists", lists = n } end end })
        end)
        if ok_lists then
            result.sections, result.entries = counts.sections, counts.entries
        else
            logger.err("[enhancer] prefetch: lists failed:", counts)
        end
        pcall(Tools.pruneLists, opts.lists_max)
    else
        result.lists_full = true
    end

    -- Old versions of covers that have since changed use up cache slots for nothing. Cleaned at
    -- the start (to know the real room) and again at the end (a cover downloaded in this run may
    -- have just replaced an older one).
    local function removeStale()
        local files = Tools.coverFiles()
        local names = {}
        for _i, f in ipairs(files) do names[#names + 1] = f.path:match("[^/]+$") end
        local stale = Plan.staleCovers(names)
        for _i, name in ipairs(stale) do os.remove(dir .. "/" .. name) end
        if #stale > 0 then
            result.stale = (result.stale or 0) + #stale
            logger.info("[enhancer] prefetch: removed", #stale, "old cover versions")
        end
        return #stale
    end
    removeStale()
    local have = Tools.coverFiles()
    local now = os.time()
    local skip = {}
    for key, at in pairs(Prefetch.failed) do
        if now - at < FAILED_FOR then skip[key] = true else Prefetch.failed[key] = nil end
    end
    if #have > opts.limit then
        for _i, path in ipairs(Plan.excess(have, opts.limit)) do os.remove(path) end
        have = Tools.coverFiles()
        result.trimmed = true
    end
    local room = Plan.room(opts.limit, #have)
    if room == 0 then
        result.skipped = "full"
        return result
    end
    local quota = math.min(opts.quota, room)

    local BookStore = require("enhancer_bookstore")
    local function exists(key) return lfs.attributes(dir .. "/" .. key .. ".jpg", "mode") == "file" end
    local candidates, picked = {}, {}
    local function consider(items)
        for _i, book in ipairs(items or {}) do candidates[#candidates + 1] = book end
        pcall(BookStore.harvest, items)
        picked = Plan.pickMissing(candidates, exists, skip, quota)
        return #picked >= quota
    end

    local full, scanned_all = false, false
    local function alive() return not opts.is_alive or opts.is_alive() end

    -- 1. Books on this device: the ones you can read offline.
    local ids = onDeviceIds()
    for chunk = 1, ON_DEVICE_CHUNKS do
        if full or not alive() then break end
        local first = (chunk - 1) * ON_DEVICE_CHUNK + 1
        if first > #ids then break end
        local slice = {}
        for i = first, math.min(first + ON_DEVICE_CHUNK - 1, #ids) do slice[#slice + 1] = tostring(ids[i]) end
        local body = fetchBooks(client, { ids = table.concat(slice, ","), size = ON_DEVICE_CHUNK, sort = "title" })
        if body then full = consider(body.items) end
    end
    -- 2. What you're reading.
    if not full and alive() then
        local body = fetchBooks(client, { readStatus = "reading", sort = "recently_read", order = "desc", page = 1, size = 50 })
        if body then full = consider(body.items) end
    end
    -- 3. The rest, newest first. Normally every page; just the first once a scan found nothing missing.
    local pages = opts.everything and Plan.FULL_SCAN_PAGES or Plan.scanPages(settings, os.time())
    for page = 1, pages do
        if full or not alive() then break end
        local body, err = fetchBooks(client, { sort = "recently_added", order = "desc", page = page, size = PAGE_SIZE })
        if not body then
            result.error = err
            break
        end
        full = consider(body.items)
        if body.hasNext ~= true or #(body.items or {}) < PAGE_SIZE then
            scanned_all = true
            break
        end
    end

    -- Download in small batches.
    local index = 1
    while index <= #picked and alive() do
        local jobs = {}
        for i = index, math.min(index + BATCH - 1, #picked) do
            local key = picked[i].key
            jobs[#jobs + 1] = { id = picked[i].id, key = key, path = dir .. "/" .. key .. ".jpg",
                temp = dir .. "/tmp/enh_" .. key .. ".part" }
        end
        index = index + BATCH
        if opts.progress then
            opts.progress{ phase = "covers", covers = result.downloaded, total = #picked, lists = (result.sections or 0) + (result.entries or 0) }
        end
        local completed, outcome = client:runInSubprocess(function()
            local done = {}
            for _i, job in ipairs(jobs) do
                local ok = client:downloadCatalogThumbnail(job.id, job.path,
                    { temp_path = job.temp, max_bytes = MAX_BYTES, background = false })
                done[job.key] = ok == true
            end
            return done
        end)
        if not completed then break end
        local body = (outcome and outcome.body) or {}
        -- A cover only counts as failed if the sync was still going afterwards: a suspend, the
        -- time cap or a dropped Wi-Fi also leave covers undone, and those should be tried again.
        local blame = alive() and NetworkMgr:isConnected()
        for _i, job in ipairs(jobs) do
            if body[job.key] then
                result.downloaded = result.downloaded + 1
            else
                result.failed = result.failed + 1
                if blame then Prefetch.failed[job.key] = os.time() end
            end
        end
    end

    if result.downloaded > 0 then removeStale() end

    -- Covers BookOrbit's open catalog remembered as missing are on disk now.
    pcall(function()
        local catalog = bo.catalog_browser
        if catalog and catalog.resetThumbnailMemo then catalog:resetThumbnailMemo() end
    end)

    settings.prefetch_clean_at = Plan.nextCleanAt(settings.prefetch_clean_at, scanned_all, #picked, os.time())
    result.have = #Tools.coverFiles()
    return result
end

--- Starts the download; on_done(result) runs when it ends. opts: quota, limit, is_alive().
function Prefetch.start(bo, opts, on_done)
    Trapper:wrap(function()
        local ok, result = pcall(run, bo, opts)
        if not ok then
            logger.err("[enhancer] prefetch failed:", result)
            result = { error = tostring(result) }
        end
        logger.info("[enhancer] prefetch:", result.skipped or "done", "covers", result.downloaded or 0,
            "failed", result.failed or 0, "list pages", result.sections or 0, "book lists", result.entries or 0,
            result.lists_full and "(saved lists full)" or "",
            result.error or "")
        local fine, err = pcall(on_done, result)
        if not fine then logger.err("[enhancer] prefetch callback failed:", err) end
    end)
end

return Prefetch
