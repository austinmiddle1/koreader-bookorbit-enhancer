--[[--
Background library copy and cover download, run by enhancer_wifisync after a sync while the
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

    local function alive() return not opts.is_alive or opts.is_alive() end

    local account = tostring(client.server_url) .. "|" .. tostring(client.username)
    -- Read-status changes made offline go first: the new library copy would otherwise bring back the old status.
    local StatusSync = require("enhancer_status_sync")
    pcall(StatusSync.flush, client, account, alive)

    -- "Download queue now": just the queued books, nothing else.
    if opts.queue_only then
        local ok_queue, ran = pcall(function()
            return require("enhancer_queue_run").run(bo, client, { alive = alive, progress = opts.progress, manual = true })
        end)
        if ok_queue then result.queue = ran else logger.err("[enhancer] prefetch: queue failed:", ran) end
        return result
    end

    -- The library copy that answers lists and search offline; cheap when nothing changed.
    local ok_catalog, copied = pcall(function()
        return require("enhancer_catalog_sync").run(client, { alive = alive, force = true,  -- every sync, not only when something seems to have changed
            account = tostring(client.server_url) .. "|" .. tostring(client.username),
            progress = function() if opts.progress then opts.progress{ phase = "catalog" } end end })
    end)
    if ok_catalog then
        pcall(StatusSync.reapply, account)
        result.catalog = copied
        if copied.error then logger.warn("[enhancer] prefetch: library copy:", copied.error) end
    else
        logger.err("[enhancer] prefetch: library copy failed:", copied)
    end

    -- Books queued from their pages while offline (only when the server answered just now).
    local Features = require("enhancer_features")
    -- A book request that has just been fulfilled joins the queue the run below downloads.
    if ok_catalog and not (type(copied) == "table" and copied.error) and alive() and Features.on("feat_book_pages") and Features.on("feat_requests") then
        local ok_req, n = pcall(function() return require("enhancer_requests_queue").run(client, bo) end)
        if not ok_req then logger.err("[enhancer] prefetch: fulfilled requests failed:", n) end
    end
    if ok_catalog and not (type(copied) == "table" and copied.error) and alive() and Features.on("feat_book_pages") then
        local ok_queue, ran = pcall(function() return require("enhancer_queue_run").run(bo, client, { alive = alive, progress = opts.progress }) end)
        if ok_queue then result.queue = ran else logger.err("[enhancer] prefetch: queue failed:", ran) end
    end
    -- The Home widget's counts for book requests (silent; only when signed in to them).
    if ok_catalog and alive() and Features.on("feat_requests") then
        pcall(function()
            local RequestsWidget = require("enhancer_requests_widget")
            if RequestsWidget.refresh(client) then
                local bo_catalog = bo.catalog_browser
                if bo_catalog then RequestsWidget.redraw(bo_catalog) end
            end
        end)
    end
    -- Each book's page (description, formats...) for the offline book page; only new or changed books.
    if ok_catalog and not (type(copied) == "table" and copied.error) and alive() and Features.on("feat_book_pages")
            and Config.get(settings, "details_fill") then
        local ok_details, filled = pcall(function()
            local DetailsSync = require("enhancer_details_sync")
            return DetailsSync.run(client, { alive = alive, account = tostring(client.server_url) .. "|" .. tostring(client.username),
                limit = (not opts.everything) and DetailsSync.PER_SYNC or nil,
                progress = function(p) if opts.progress then opts.progress(p) end end })
        end)
        if ok_details then result.details = filled else logger.err("[enhancer] prefetch: details failed:", filled) end
    end

    if opts.covers == false or not alive() then return result end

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

    -- Which books to look at comes from the library copy when this run brought it up to date (no requests);
    -- otherwise from the server.
    local from_copy = ok_catalog and type(copied) == "table" and not copied.error
        and require("enhancer_catalog").belongsTo(tostring(client.server_url) .. "|" .. tostring(client.username))
    local function listBooks(query)
        if from_copy then
            local ok_local, body = pcall(require("enhancer_catalog").answerBooks, query)
            if ok_local and body then return body end
        end
        return fetchBooks(client, query)
    end
    local function exists(key) return lfs.attributes(dir .. "/" .. key .. ".jpg", "mode") == "file" end
    local candidates, picked = {}, {}
    local function consider(items)
        for _i, book in ipairs(items or {}) do candidates[#candidates + 1] = book end
        picked = Plan.pickMissing(candidates, exists, skip, quota)
        return #picked >= quota
    end

    local full, scanned_all = false, false

    -- 1. Books on this device: the ones you can read offline.
    local ids = onDeviceIds()
    for chunk = 1, ON_DEVICE_CHUNKS do
        if full or not alive() then break end
        local first = (chunk - 1) * ON_DEVICE_CHUNK + 1
        if first > #ids then break end
        local slice = {}
        for i = first, math.min(first + ON_DEVICE_CHUNK - 1, #ids) do slice[#slice + 1] = tostring(ids[i]) end
        local body = listBooks({ ids = table.concat(slice, ","), size = ON_DEVICE_CHUNK, sort = "title", order = "asc", page = 1 })
        if body then full = consider(body.items) end
    end
    -- 2. What you're reading.
    if not full and alive() then
        local body = listBooks({ readStatus = "reading", sort = "recently_read", order = "desc", page = 1, size = 50 })
        if body then full = consider(body.items) end
    end
    -- 3. The rest, newest first. Normally every page; just the first once a scan found nothing missing.
    local pages = opts.everything and Plan.FULL_SCAN_PAGES or Plan.scanPages(settings, os.time())
    for page = 1, pages do
        if full or not alive() then break end
        local body, err = listBooks({ sort = "recently_added", order = "desc", page = page, size = PAGE_SIZE })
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
            opts.progress{ phase = "covers", covers = result.downloaded, total = #picked }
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
            "failed", result.failed or 0, "library copy",
            result.catalog and (result.catalog.walked and "walked" or result.catalog.error or "current") or "-",
            result.error or "")
        local fine, err = pcall(on_done, result)
        if not fine then logger.err("[enhancer] prefetch callback failed:", err) end
    end)
end

return Prefetch
