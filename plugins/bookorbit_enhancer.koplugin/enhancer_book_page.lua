--[[--
The offline book page (spec: docs/spec/book-details-and-queue.md): every book opens to its description,
formats and status from the details store, and its Download button becomes "Queue download". Wraps on
BookOrbit's detail page (pinned v3.6.0); every wrap falls back to BookOrbit's own on an error.

A detail built here carries `_enh_offline`; it is never saved into BookOrbit's own detail cache, and its
files have no download URLs, so nothing downloads from it: the queue fetches a fresh page when it runs.
--]]
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local BookPage = { installed = false }

--- The feature's switch (and the offline library it needs), read each time: changes apply at once.
function BookPage.enabled() return require("enhancer_features").on("feat_book_pages") end

local function accountOf(catalog)
    local client = catalog.client or {}
    return tostring(client.server_url) .. "|" .. tostring(client.username)
end

--- A detail table for the page from the store (nil if the book isn't stored or the store is another account's):
--- the stored page, with the fresher status and progress from the library copy.
function BookPage.detailFor(catalog, book_id)
    if not BookPage.enabled() then return nil end
    local Details = require("enhancer_details")
    if not Details.belongsTo(accountOf(catalog)) then return nil end
    local stored = Details.get(book_id)
    if not stored then return nil end
    local ok, body = pcall(function()
        return require("enhancer_catalog").answerBooks({ ids = tostring(book_id), size = 1, page = 1, sort = "title", order = "asc" })
    end)
    local item = ok and type(body) == "table" and body.items and body.items[1] or nil
    if item then
        for _i, key in ipairs({ "readStatus", "progressPercentage", "lastReadAt", "rating" }) do
            if item[key] ~= nil then stored[key] = item[key] end
        end
    end
    -- The similar shelf: the stored ids, as books from the library copy (BookOrbit builds the shelf from relatedSections).
    if type(stored.similarIds) == "table" and #stored.similarIds > 0 then
        local ok_similar, shelf = pcall(function()
            local ids = {}
            for _i, id in ipairs(stored.similarIds) do ids[#ids + 1] = tostring(id) end
            local answer = require("enhancer_catalog").answerBooks({ ids = table.concat(ids, ","), size = #ids, page = 1, sort = "title", order = "asc" })
            return require("enhancer_details_plan").similarBooks(stored.similarIds, answer and answer.items)
        end)
        if ok_similar and #shelf > 0 then stored.relatedSections = { { id = "similar", books = shelf } } end
    end
    local Queue = require("enhancer_queue")
    local rating = Queue.pendingRatings(accountOf(catalog))[tostring(book_id)]
    if rating ~= nil then stored.rating = rating > 0 and rating or nil end
    stored._enh_offline = true
    return stored
end

--- True if the store can answer for this catalog's account (books may then open from their lists offline).
function BookPage.available(catalog)
    if not BookPage.enabled() then return false end
    local ok, yes = pcall(function() return require("enhancer_details").belongsTo(accountOf(catalog)) end)
    return ok and yes == true
end

-- The ids a bulk source stands for: its own list, or (a filter such as an author) the library copy's answer.
local function sourceIds(source)
    if source.kind == "ids" then return source.ids or {} end
    local Catalog = require("enhancer_catalog")
    local ids = {}
    for page = 1, 200 do
        local query = {}
        for k, v in pairs(source.params or {}) do query[k] = v end
        query.page, query.size = page, 100
        query.sort = query.sort or "title"
        query.order = query.order or "asc"
        local body = Catalog.answerBooks(query)
        if not body then error("the library copy can't answer this list") end
        for _i, item in ipairs(body.items or {}) do ids[#ids + 1] = item.id end
        if body.hasNext ~= true or #(body.items or {}) == 0 then break end
    end
    return ids
end

--- Asks, then queues every book of a bulk source that isn't on the device or queued yet (the file chosen as
--- for a single book). Offline only: online, BookOrbit's own bulk download runs.
function BookPage.confirmQueueSource(catalog, source)
    local Details, Queue = require("enhancer_details"), require("enhancer_queue")
    local account = accountOf(catalog)
    local entries, bytes, have, nofile = {}, 0, 0, 0
    for _i, id in ipairs(sourceIds(source)) do
        if catalog:onDeviceBookPath({ id = id }) or Queue.has(account, id) then
            have = have + 1
        else
            local stored = Details.get(id)
            local file = stored and catalog:nextDownloadFile(catalog:supportedFiles(stored))
            if file then
                entries[#entries + 1] = { id = id, title = stored.title, authors = stored.authors, fileId = file.id,
                    format = file.format, bytes = file.sizeBytes or file.sourceSizeBytes }
                bytes = bytes + (tonumber(file.sizeBytes or file.sourceSizeBytes) or 0)
            else
                nofile = nofile + 1
            end
        end
    end
    local Toast = require("bookorbit_toast")
    if #entries == 0 then
        Toast.show(_("Nothing new to queue"), { icon = "info" })
        return
    end
    local lines = { T(_("Queue %1 books (%2) to download on later syncs?"), #entries, require("util").getFriendlySize(bytes) or "0 B") }
    lines[#lines + 1] = _("A sync downloads a few books at a time, so a big queue takes a while.")
    if have > 0 then lines[#lines + 1] = T(_("%1 are already on this device or queued."), have) end
    if nofile > 0 then lines[#lines + 1] = T(_("%1 have no file this reader can open."), nofile) end
    require("bookorbit_dialog_ui").confirm{ title = _("Queue downloads"), text = table.concat(lines, "\n\n"),
        ok_label = _("Queue"), on_ok = function()
            for _i, entry in ipairs(entries) do Queue.add(account, entry) end
            Toast.show(T(_("Queued %1 books"), #entries), { icon = "download" })
            if catalog.updateItems then pcall(catalog.updateItems, catalog, nil, true) end
        end }
end

--- Shows the page from the store. Returns false if the book isn't stored.
function BookPage.show(catalog, book_id, opts)
    if not BookPage.enabled() then return false end
    local detail = BookPage.detailFor(catalog, book_id)
    if not detail then return false end
    opts = opts or {}
    catalog:showBookDetail(detail, { stale = true, push = opts.push, list = opts.list })
    logger.info("[enhancer] book page: book", book_id, "shown from the details store")
    return true
end

-- The queue action on the primary button, from the page's model d (BookOrbit's DetailData.build result).
local function queueButton(catalog, d, detail)
    local p = d.primary
    if not BookPage.enabled() or not p or d.on_device or not detail or detail.id == nil then return end
    -- "offline": no Wi-Fi. "download" on a page from the store: Wi-Fi is up but the server didn't answer.
    -- With the server answering, Download works at once, as in BookOrbit.
    if not (p.kind == "offline" or (p.kind == "download" and detail._enh_offline)) then return end
    -- BookOrbit's "offline" button names no file; the page's first usable one is what it would download.
    local entry = p.entry or (d.usable and d.usable[1])
    if not (entry and entry.file) then return end
    if require("enhancer_queue").has(accountOf(catalog), detail.id) then
        d.primary = { kind = "queued", icon = "clock", labels = { _("Queued · tap to cancel"), _("Queued") } }
        return
    end
    local labels = {}
    if entry.size then labels[#labels + 1] = T(_("Queue download · %1"), entry.size) end
    labels[#labels + 1] = _("Queue download")
    labels[#labels + 1] = _("Queue")
    d.primary = { kind = "queue", icon = "download", labels = labels, entry = entry }
end

local function wrap(class, name, make)
    local orig = class[name]
    if type(orig) ~= "function" then
        logger.warn("[enhancer] book page:", name, "not found, skipping")
        return false
    end
    class[name] = make(orig)
    return true
end

function BookPage.install(Catalog)
    if BookPage.installed then return true end
    local ok_data, DetailData = pcall(require, "bookorbit_detail_data")
    if not ok_data or type(DetailData) ~= "table" then return false end
    local fine = true

    fine = wrap(DetailData, "build", function(orig)
        return function(catalog, context, now, ...)
            local d = orig(catalog, context, now, ...)
            local ok, err = pcall(queueButton, catalog, d, context and context.detail)
            if not ok then logger.err("[enhancer] book page: queue button failed:", err) end
            return d
        end
    end) and fine

    fine = wrap(Catalog, "detailPrimary", function(orig)
        return function(self, d, detail, from_cover)
            local kind = d and d.primary and d.primary.kind
            if kind ~= "queue" and kind ~= "queued" then return orig(self, d, detail, from_cover) end
            if from_cover then return end
            local ok, err = pcall(function()
                local Queue = require("enhancer_queue")
                local Toast = require("bookorbit_toast")
                local account = accountOf(self)
                if kind == "queued" then
                    Queue.remove(account, detail.id)
                    Toast.show(_("Removed from the download queue"), { icon = "x" })
                else
                    local file = d.primary.entry.file
                    Queue.add(account, { id = detail.id, title = detail.title, authors = detail.authors,
                        fileId = file.id, format = file.format, bytes = file.sizeBytes or file.sourceSizeBytes })
                    Toast.show(_("Queued. It downloads on the next sync."), { icon = "download" })
                end
                self:updateItems(nil, true)
            end)
            if not ok then logger.err("[enhancer] book page: queue action failed:", err) end
        end
    end) and fine

    -- Read status offline (or with the server not answering): written into the library copy now and sent by the
    -- next sync. Every status in BookOrbit's UI (the menu rows, the status sheet) goes through this one function.
    fine = wrap(Catalog, "applyReadStatus", function(orig)
        return function(self, detail, status)
            local NetworkMgr = require("ui/network/manager")
            if not BookPage.enabled() or (NetworkMgr:isConnected() and not (detail and detail._enh_offline)) then return orig(self, detail, status) end
            local ok, err = pcall(function()
                local Toast = require("bookorbit_toast")
                require("enhancer_queue").setStatus(accountOf(self), detail.id, status)
                require("enhancer_catalog").close()  -- the read-only handle would lock the write
                require("enhancer_catalog_store").setReadStatus(detail.id, status)
                detail.readStatus = status
                self:markStackDirty()
                self:updateVisibleBookSummary(detail)
                self:refreshDetailView()
                Toast.show(T(_("Marked %1 · sent on the next sync"), DetailData.statusLabel(status)))
            end)
            if not ok then logger.err("[enhancer] book page: offline status failed:", err) end
        end
    end) and fine

    -- A rating offline (or with the server not answering): shown at once, sent by the next sync.
    fine = wrap(Catalog, "applyRating", function(orig)
        return function(self, detail, rating)
            local NetworkMgr = require("ui/network/manager")
            if not BookPage.enabled() or (NetworkMgr:isConnected() and not (detail and detail._enh_offline)) then return orig(self, detail, rating) end
            local ok, err = pcall(function()
                local Toast = require("bookorbit_toast")
                require("enhancer_queue").setRating(accountOf(self), detail.id, rating)
                detail.rating = rating
                self:markStackDirty()
                self:updateVisibleBookSummary(detail)
                self:refreshDetailView()
                Toast.show(rating and _("Rating saved · sent on the next sync") or _("Rating cleared · sent on the next sync"))
            end)
            if not ok then logger.err("[enhancer] book page: offline rating failed:", err) end
        end
    end) and fine

    -- Download (all / selected / this page) offline: queues the books instead of asking for Wi-Fi.
    fine = wrap(Catalog, "confirmBulkSource", function(orig)
        return function(self, source)
            local NetworkMgr = require("ui/network/manager")
            if NetworkMgr:isConnected() or not BookPage.available(self) then return orig(self, source) end
            local ok, err = pcall(BookPage.confirmQueueSource, self, source)
            if not ok then
                logger.err("[enhancer] book page: queueing failed:", err)
                return orig(self, source)
            end
        end
    end) and fine

    -- A page built from the store isn't BookOrbit's own saved page.
    fine = wrap(Catalog, "cacheBookDetail", function(orig)
        return function(self, detail, ...)
            if type(detail) == "table" and detail._enh_offline then return end
            return orig(self, detail, ...)
        end
    end) and fine

    -- Nothing here can download without a URL: hide Download options on a page from the store.
    fine = wrap(Catalog, "detailMenuItems", function(orig)
        return function(self, d, detail, ...)
            local items = orig(self, d, detail, ...)
            -- "Want to read" next to "Mark as read" (the status sheet has it too, but a menu row is quicker).
            if BookPage.enabled() and d and d.status ~= "want_to_read" and d.status ~= "read" and d.status ~= "reading" then
                table.insert(items, 2, { icon = "bookmark", label = _("Want to read"), action = { kind = "status", value = "want_to_read" } })
            end
            if detail and detail._enh_offline then
                local kept = {}
                for _i, item in ipairs(items) do
                    if not (item.action and item.action.kind == "download-options") then kept[#kept + 1] = item end
                end
                items = kept
            end
            -- BookOrbit keeps a parallel list for the keyboard/focus order: rebuild it from the final rows.
            self._detail_menu_items = {}
            for _i, item in ipairs(items) do
                self._detail_menu_items[#self._detail_menu_items + 1] = { icon = item.icon, label = item.label, separator = item.separator }
            end
            return items
        end
    end) and fine

    -- Offline lists: BookOrbit refuses books that aren't on the device (a toast, covers dimmed). With the
    -- details store every book has a page, so tapping opens it and nothing is dimmed.
    fine = wrap(Catalog, "listRun", function(orig)
        return function(self, action, region, hold)
            local context = self.current_context or {}
            if not hold and action and action.kind == "open-book" and action.book and context.list_offline
                    and not (self.isBulkSelectionActive and self:isBulkSelectionActive()) and BookPage.available(self) then
                local path = self:onDeviceBookPath(action.book)
                if not (type(path) == "string" and path ~= "") then
                    return self:loadBookDetail(action.book.id)
                end
            end
            return orig(self, action, region, hold)
        end
    end) and fine
    fine = wrap(Catalog, "listEnv", function(orig)
        return function(self, ...)
            local env = orig(self, ...)
            if type(env) == "table" and env.offline and BookPage.available(self) then env.offline = false end
            return env
        end
    end) and fine
    fine = wrap(Catalog, "listOfflineBand", function(orig)
        return function(self, ...)
            local band = orig(self, ...)
            if type(band) == "table" and type(band.note) == "string" and BookPage.available(self) then
                band.note = band.note:gsub("Books on this device open%.", _("Tap a book for its page."))
            end
            return band
        end
    end) and fine

    -- A page from the store always reads as the offline cache, whichever path opened it.
    fine = wrap(Catalog, "showBookDetail", function(orig)
        return function(self, detail, opts)
            if type(detail) == "table" and detail._enh_offline then
                opts = opts or {}
                opts.stale = true
            end
            return orig(self, detail, opts)
        end
    end) and fine

    -- The long-press sheet downloads straight away: for a book from the store, open its full page instead.
    fine = wrap(Catalog, "showBookActionSheet", function(orig)
        return function(self, detail, opts)
            if type(detail) == "table" and detail._enh_offline then
                return self:showBookDetail(detail, { push = true })
            end
            return orig(self, detail, opts)
        end
    end) and fine

    -- Wi-Fi up but the server not answering: the page from the store instead of a retry prompt.
    fine = wrap(Catalog, "fetchDeliveryBook", function(orig)
        return function(self, book_id, ...)
            local body, err, errbody = orig(self, book_id, ...)
            if body or not err or err == "cancelled" or type(err) == "number" then return body, err, errbody end
            local detail = BookPage.detailFor(self, book_id)
            if detail then
                logger.info("[enhancer] book page: server unreachable, book", book_id, "from the details store")
                return detail
            end
            return body, err, errbody
        end
    end) and fine

    BookPage.installed = true  -- wrapped once whatever happened; Health reports the result
    return fine
end

return BookPage
