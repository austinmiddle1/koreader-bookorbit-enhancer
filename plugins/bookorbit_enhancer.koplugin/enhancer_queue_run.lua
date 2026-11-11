--[[--
Runs the download queue during the background sync (enhancer_prefetch.lua), after the library copy. Spec:
docs/spec/book-details-and-queue.md. Each due book gets a fresh page from the server (a new download
selection), then goes through BookOrbit's own download with a silent reporter, so the file is placed and
linked exactly as a download from the book's page, and Home sees it on the device.

Runs inside a Trapper coroutine (the prefetch's), where BookOrbit's downloadFile runs inline and reports
before it returns.
--]]
local Config = require("enhancer_config")
local Device = require("device")
local Queue = require("enhancer_queue")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Run = {}

local SPACE_MARGIN = 50 * 1024 * 1024

-- Battery rule from the settings: at least queue_min_battery percent unless charging; with "only while
-- charging" on, charging only. A person pressing "Download queue now" skips the charging rule.
local function batteryOk(settings, manual)
    if not Device:hasBattery() then return true end
    local ok, cap, charging = pcall(function()
        local p = Device:getPowerDevice()
        return p:getCapacity(), p:isCharging()
    end)
    if not ok then return false end
    if charging == true then return true end
    if Config.get(settings, "queue_charging_only") and not manual then return false end
    return (tonumber(cap) or 0) >= Config.get(settings, "queue_min_battery")
end

-- A fresh page for the book in the user's delivery variant, fetched in a subprocess without any UI.
local function freshDetail(client, catalog, book_id)
    local Delivery = require("bookorbit_delivery")
    local completed, result = client:runInSubprocess(function()
        local variant, err = Delivery.resolve(catalog.settings, client)
        if err then return nil, err end
        return client:catalogBook(book_id, variant)
    end)
    if not completed then return nil, "cancelled" end
    if not result or type(result.body) ~= "table" then return nil, result and result.err or "failed" end
    return result.body
end

--- Downloads the due queued books, within the limits in the settings (all of them when opts.manual). opts:
--- alive(), progress(), manual. Returns { done =, failed =, skipped = }.
function Run.run(bo, client, opts)
    local out = { done = 0, failed = 0 }
    local catalog = bo and bo.catalog_browser
    if not catalog then out.skipped = "no_catalog"; return out end
    local account = tostring(client.server_url) .. "|" .. tostring(client.username)
    local queue = Queue.list(account)
    if #queue == 0 then return out end
    local settings = Config.store(G_reader_settings)
    if not batteryOk(settings, opts.manual) then out.skipped = "battery"; return out end
    local alive = opts.alive or function() return true end
    local CatalogUtil = require("bookorbit_catalog_util")

    local due
    if opts.manual then
        due = Queue.Plan.due(queue, math.huge, { books = math.huge, bytes = math.huge })
    else
        due = Queue.Plan.due(queue, os.time(), { books = Config.effective(settings, "queue_books"),
            bytes = Config.effective(settings, "queue_mb") * 1024 * 1024 })
    end
    logger.info("[enhancer] queue:", #due, "due of", #queue)
    for i, entry in ipairs(due) do
        if not alive() then break end
        if opts.progress then opts.progress{ phase = "queue", done = i - 1, total = #due, title = entry.title } end

        if catalog:onDeviceBookPath({ id = entry.id }) then
            Queue.remove(account, entry.id)  -- got here another way
        else
            local detail, err = freshDetail(client, catalog, entry.id)
            local result
            if detail then
                local files = catalog:supportedFiles(detail)
                local file
                for _i, candidate in ipairs(files) do
                    if candidate.id == entry.fileId then file = candidate end
                end
                file = file or catalog:nextDownloadFile(files)
                if not file then
                    err = 404  -- no file this reader can open any more
                else
                    local path = catalog:getLocalDownloadPath(CatalogUtil.safeFilenameBase(detail), string.lower(file.format or "bin"), file.devicePath)
                    local usage = util.diskUsage(catalog:getCurrentDownloadDir())
                    if usage and usage.available and usage.available < (file.sizeBytes or 0) + SPACE_MARGIN then
                        logger.warn("[enhancer] queue: not enough room for", entry.title, "- stopping")
                        out.skipped = "space"
                        break
                    end
                    if lfs.attributes(path, "mode") == "file" then
                        result = { ok = true, linked = catalog:linkDownloadedFile(path, file) }
                    else
                        catalog:downloadFile(path, detail, file, {
                            progress = function() end,
                            finished = function(ok, why, _path, linked) result = { ok = ok, err = why, linked = linked } end,
                        })
                    end
                    if not result then break end  -- ran off the coroutine: can't wait for it here
                    if not result.ok then err = result.err or "failed" end
                end
            end
            if err == "cancelled" then break end  -- a suspend, or the person started a download: no penalty
            if err then
                local kept = Queue.Plan.failed(entry, os.time(), err == 404)
                if not kept then Queue.remove(account, entry.id) end
                Queue.save()
                out.failed = out.failed + 1
                logger.warn("[enhancer] queue: book", entry.id, "failed:", err, kept and "(will retry)" or "(dropped)")
            else
                Queue.remove(account, entry.id)
                out.done = out.done + 1
                logger.info("[enhancer] queue: downloaded", entry.title, "linked:", tostring(result and result.linked))
            end
        end
    end
    return out
end

return Run
