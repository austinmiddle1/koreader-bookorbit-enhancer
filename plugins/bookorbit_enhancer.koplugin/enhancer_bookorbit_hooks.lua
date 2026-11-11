--[[--
Wraps on the BookOrbit plugin (pinned v3.6.0) so its home page works offline
and nothing it does on its own prompts for Wi-Fi. Spec:
docs/spec/phase-1-wifi-sync-offline.md. Installed once per process: the
catalog mixins are copied onto the BookOrbitCatalog class, so one wrap there
covers every caller.
--]]
local NetworkMgr = require("ui/network/manager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Hooks = { installed = false, plugin_installed = false }

local OFFLINE = "offline"

-- Read paths: offline, these run against saved pages instead of prompting.
local READ_PATHS = {
    "loadBooks", "loadSection", "loadShelves", "loadDashboardRoot",
    "refreshCurrent", "loadAdjacentPageBook", "listSearch",
}

local function offline() return not NetworkMgr:isConnected() end

local function wrap(class, name, make)
    local orig = class[name]
    if type(orig) ~= "function" then
        logger.warn("[enhancer] hooks:", name, "not found, skipping")
        return false
    end
    class[name] = make(orig)
    return true
end

-- Our behaviour under pcall; any error logs and runs the original instead.
local function guarded(name, orig, fn)
    return function(...)
        local results = { pcall(fn, ...) }
        if results[1] then return unpack(results, 2, table.maxn(results)) end
        logger.err("[enhancer] hooks:", name, "failed, using BookOrbit's own:", results[2])
        return orig(...)
    end
end

local read_depth = 0

-- ------------------------------------------------------- saved sections
-- BookOrbit saves book lists for offline use but not Series, Authors,
-- Collections or SmartScopes. We save them in the same store (keyed by account +
-- section + request) and serve them when offline.
--
-- fetch() only gets a label and a closure, so loadSection / loadShelves leave a
-- note on the catalog saying which request comes next; fetch matches it by its
-- exact label and builds the key then (the request's size only exists by then).
local function listCache()
    local ok, ListCache = pcall(require, "bookorbit_list_cache")
    return ok and ListCache or nil
end

local function accountOf(self)
    local client = self.client or {}
    return tostring(client.server_url) .. "|" .. tostring(client.username)
end

-- The saved-list query for the request this fetch is, or nil if it isn't one we save.
local function sectionQuery(self, text)
    local req = self._enh_req
    if not req or text ~= req.text then return nil end
    if req.kind == "section" then
        self._enh_req = nil
        local ok, params = pcall(self.listSectionParams, self, req.section, req.opts)
        if not ok then return nil end
        local query = { _section = req.section }
        for k, v in pairs(params) do query[k] = v end
        return query
    end
    if req.kind == "search" then
        -- the search screen asks authors, then series, then books, all labelled "Searching..."
        req.n = req.n + 1
        if req.n >= 3 then self._enh_req = nil end
        if req.n == 1 then return { _section = "authors", _search = true, q = req.q, size = 12 } end
        if req.n == 2 then return { _section = "series", _search = true, q = req.q, size = 12 } end
        return { _books = true, _search = true, q = req.q, sort = "title", page = 1, size = 48 }
    end
    -- shelves: three fetches with one label, one per section, in order
    req.n = req.n + 1
    local section = req.sections[req.n]
    if req.n >= #req.sections then self._enh_req = nil end
    return section and { _section = section } or nil
end

-- The local catalog's answer to a section request (Series, Authors, shelves, search), or nil.
local function catalogSection(self, query)
    local ok, answer = pcall(function()
        local LocalCatalog = require("enhancer_catalog")
        if not LocalCatalog.belongsTo(accountOf(self)) then return nil end
        local params = {}
        for k, v in pairs(query) do
            if k:sub(1, 1) ~= "_" then params[k] = v end
        end
        if query._books then return LocalCatalog.answerBooks(params) end
        if query._section == "series" or query._section == "authors" then
            return LocalCatalog.answerSection(query._section, params)
        end
        return LocalCatalog.answerShelf(query._section)
    end)
    return ok and answer or nil
end

local function savedSection(self, query)
    local ListCache = listCache()
    if not ListCache then return nil end
    local ok, saved = pcall(function() return ListCache.get(ListCache.key(accountOf(self), query)) end)
    return ok and saved and saved.body or nil
end

local function saveSection(self, query, body)
    local ListCache = listCache()
    if not ListCache then return end
    pcall(function() ListCache.put(ListCache.key(accountOf(self), query), body) end)
end

-- ------------------------------------------------------------ On device
-- The books on this device, in title order: from the library copy, and from the file itself for any
-- the copy doesn't have.
local function localOnDeviceBooks(self, ids_csv)
    local Paging = require("enhancer_paging")
    self:refreshOnDevice()
    local ids = ids_csv and Paging.ids(ids_csv) or nil
    if not ids then
        ids = {}
        for book_id in pairs(self.on_device or {}) do table.insert(ids, book_id) end
    end
    local here, wanted = {}, {}
    for _i, book_id in ipairs(ids) do
        local path = self:onDeviceBookPath({ id = book_id })
        if path then
            here[tostring(book_id)] = path
            wanted[#wanted + 1] = tostring(book_id)
        end
    end
    local items, found = {}, {}
    pcall(function()
        local LocalCatalog = require("enhancer_catalog")
        if not LocalCatalog.belongsTo(accountOf(self)) then return end
        for first = 1, #wanted, 100 do
            local chunk = table.concat(wanted, ",", first, math.min(first + 99, #wanted))
            local body = LocalCatalog.answerBooks({ ids = chunk, sort = "title", order = "asc", page = 1, size = 100 })
            for _i, book in ipairs(body and body.items or {}) do
                if not found[tostring(book.id)] then
                    found[tostring(book.id)] = true
                    items[#items + 1] = book
                end
            end
        end
    end)
    for _i, book_id in ipairs(wanted) do
        if not found[book_id] then
            items[#items + 1] = require("enhancer_local_book").fromFile(book_id, here[book_id])
        end
    end
    table.sort(items, function(a, b)
        return tostring(a.title or ""):lower() < tostring(b.title or ""):lower()
    end)
    return items
end

-- Offline On device pages: same request BookOrbit would send, answered locally.
local function fetchOnDevicePage(self, params, title, push)
    local Paging = require("enhancer_paging")
    local query = {}
    for k, v in pairs(params) do query[k] = v end
    query.page = query.page or 1
    query.sort = "title"
    query.order = "asc"
    query.size = query.size or self:listBookPageSize(query)
    local items = localOnDeviceBooks(self, params.ids)
    local body = Paging.slice(items, query)
    logger.info("[enhancer] hooks: On device page", body.page, "built offline,", #body.items, "of", body.total)
    self:showBookPage(body, query, title or _("On device"), push ~= false, { offline_saved_at = os.time() })
end

-- Offline tap on a book with no saved details: open it if it is here (as the
-- stock Kobo does), otherwise offer to connect instead of prompting.
local function bookOffline(self, book_id, orig, ...)
    local args = { ... }
    if self.cachedBookDetail and self:cachedBookDetail(book_id) then return orig(self, book_id, unpack(args)) end
    local path = self:onDeviceBookPath({ id = book_id })
    if path then
        logger.info("[enhancer] hooks: offline, opening the book on this device:", book_id)
        return self:openDownloadedFile(path)
    end
    -- Every book opens from the details store (its Download button queues the book).
    local ok_page, shown = pcall(function() return require("enhancer_book_page").show(self, book_id, args[1]) end)
    if ok_page and shown then return end
    if not ok_page then logger.err("[enhancer] hooks: book page failed:", shown) end
    return self:showRetry(OFFLINE, function() orig(self, book_id, unpack(args)) end)
end

local function install(Catalog)
    local Trapper = require("ui/trapper")

    for _i, name in ipairs(READ_PATHS) do
        wrap(Catalog, name, function(orig)
            return function(...)
                read_depth = read_depth + 1
                local results = { pcall(orig, ...) }
                read_depth = read_depth - 1
                if not results[1] then error(results[2], 0) end
                return unpack(results, 2, table.maxn(results))
            end
        end)
    end

    wrap(Catalog, "runConnected", function(orig)
        return guarded("runConnected", orig, function(self, fn)
            if read_depth > 0 and not self._enhancer_force_connect and offline() then
                logger.info("[enhancer] hooks: offline read, no Wi-Fi prompt")
                return Trapper:wrap(fn)
            end
            return orig(self, fn)
        end)
    end)

    -- Offline, never touch the network: callers fall back to saved pages.
    wrap(Catalog, "fetch", function(orig)
        return function(self, text, fn, opts)
            local query = self._enh_req and sectionQuery(self, text) or nil
            if offline() then
                local local_body = query and catalogSection(self, query)
                if local_body then
                    logger.info("[enhancer] hooks: offline, answered from the local catalog:", query._section or "books")
                    return local_body
                end
                local saved = query and savedSection(self, query)
                if saved then
                    logger.info("[enhancer] hooks: offline, showing the saved", query._section, "list")
                    return saved
                end
                if query then
                    local ListCache = listCache()
                    logger.info("[enhancer] hooks: no saved page for", ListCache and ListCache.key("", query) or "?")
                end
                logger.dbg("[enhancer] hooks: offline fetch short-circuited:", text)
                return nil, OFFLINE
            end
            local body, err, errbody = orig(self, text, fn, opts)
            if query and not query._search and type(body) == "table" and not err then saveSection(self, query, body) end
            -- Wi-Fi up but the server unreachable (a captive portal, the server down): the same
            -- answer as offline. A status code means the server did answer, which must show.
            if query and not body and err and err ~= "cancelled" and type(err) ~= "number" then
                local local_body = catalogSection(self, query)
                if local_body then
                    logger.info("[enhancer] hooks: server unreachable, answered from the local catalog:", query._section or "books")
                    return local_body
                end
            end
            return body, err, errbody
        end
    end)

    wrap(Catalog, "loadSection", function(orig)
        return function(self, section, opts)
            opts = opts or {}
            if section == "authors" or section == "series" then
                local ok, title = pcall(self.titleForSection, self, section)
                if ok then
                    self._enh_req = { kind = "section", section = section, opts = opts, text = T(_("Opening %1…"), title) }
                end
            end
            return orig(self, section, opts)
        end
    end)
    wrap(Catalog, "loadShelves", function(orig)
        return function(self, opts)
            self._enh_req = { kind = "shelves", n = 0, text = _("Opening shelves…"),
                sections = { "libraries", "collections", "smart-scopes" } }
            return orig(self, opts)
        end
    end)

    wrap(Catalog, "listSearch", function(orig)
        return function(self, q, opts)
            q = require("util").trim(q or "")
            self._enh_req = { kind = "search", n = 0, q = q, text = _("Searching...") }
            return orig(self, q, opts)
        end
    end)

    -- A book list the server didn't answer: the local catalog first, then the page saved earlier.
    wrap(Catalog, "listSavedPage", function(orig)
        return function(self, query, err)
            if type(err) ~= "number" then
                local ok, body = pcall(function()
                    local LocalCatalog = require("enhancer_catalog")
                    if not LocalCatalog.belongsTo(accountOf(self)) then return nil end
                    return LocalCatalog.answerBooks(query)
                end)
                if ok and body then
                    local synced = require("enhancer_catalog").syncedAt() or os.time()
                    logger.info("[enhancer] hooks: book list answered from the local catalog")
                    return { body = body, saved_at = synced }
                end
            end
            return orig(self, query, err)
        end
    end)

    -- Coming back to Home from a book, BookOrbit can build the board's data while its on-device lookup is
    -- still empty (it has been marked filled, but holds nothing), so the Continue reading button turns into a
    -- greyed download button and On device says "0 books here" until something else redraws. When a book is
    -- reported as not on the device and the lookup is empty, the lookup is filled from BookOrbit's own saved
    -- state (the same call refreshOnDevice makes) and asked again.
    wrap(Catalog, "isOnDevice", function(orig)
        return guarded("isOnDevice", orig, function(self, book, ...)
            local on = orig(self, book, ...)
            if on or not (book and book.id) or next(self.on_device or {}) ~= nil then return on end
            local State = require("bookorbit_state_manager")
            local ok, maps = pcall(State.onDeviceMaps)
            if not (ok and type(maps) == "table" and type(maps.byBookId) == "table" and next(maps.byBookId) ~= nil) then return on end
            self.on_device, self.on_device_files, self.on_device_generation = maps.byBookId, maps.byFileId, maps.generation
            logger.info("[enhancer] hooks: on-device lookup was empty, refilled with", "books")
            return orig(self, book, ...)
        end)
    end)

    wrap(Catalog, "errorText", function(orig)
        return function(self, err)
            if err == OFFLINE then return _("Not saved on this device. Tap to connect.") end
            return orig(self, err)
        end
    end)

    -- An offline error's retry connects for real.
    wrap(Catalog, "showRetry", function(orig)
        return function(self, err, retry_fn)
            if err == OFFLINE and retry_fn then
                local inner = retry_fn
                retry_fn = function(...)
                    self._enhancer_force_connect = true
                    local ok, e = pcall(inner, ...)
                    self._enhancer_force_connect = nil
                    if not ok then error(e, 0) end
                end
            end
            return orig(self, err, retry_fn)
        end
    end)

    -- BookOrbit learns the server's capabilities once per session, in memory.
    -- They change the list request (and so the saved page's key), so after a
    -- restart offline every saved list missed. Keep the last answer and reuse
    -- it while offline.
    local ok_caps, Capabilities = pcall(require, "bookorbit_capabilities")
    if ok_caps and type(Capabilities) == "table" then
        local function capsKey(client)
            return tostring(client and client.server_url) .. "|" .. tostring(client and client.username)
        end
        wrap(Capabilities, "remember", function(orig)
            return function(client, body)
                pcall(function()
                    local s = G_reader_settings:readSetting("bookorbit_enhancer") or {}
                    s.capabilities = s.capabilities or {}
                    s.capabilities[capsKey(client)] = {
                        capabilities = (body or {}).capabilities or {},
                        serverVersion = body and body.serverVersion or nil,
                    }
                    G_reader_settings:saveSetting("bookorbit_enhancer", s)
                end)
                return orig(client, body)
            end
        end)
        wrap(Catalog, "listEnsureCapabilities", function(orig)
            return guarded("listEnsureCapabilities", orig, function(self)
                if Capabilities.cached(self.client) then return end
                local s = G_reader_settings:readSetting("bookorbit_enhancer") or {}
                local saved = s.capabilities and s.capabilities[capsKey(self.client)]
                -- Offline there is nothing to ask; with Wi-Fi up but the server unreachable the ask
                -- fails and leaves them unknown. Either way the last answer keeps the requests (and
                -- so the local catalog's answers) the same shape.
                if offline() and saved then
                    logger.info("[enhancer] hooks: offline, reusing the saved server capabilities")
                    Capabilities.remember(self.client, saved)
                    return
                end
                orig(self)
                if saved and not Capabilities.cached(self.client) then
                    logger.info("[enhancer] hooks: server unreachable, reusing the saved server capabilities")
                    Capabilities.remember(self.client, saved)
                end
            end)
        end)
    end

    wrap(Catalog, "fetchBookPage", function(orig)
        return guarded("fetchBookPage", orig, function(self, params, title, push)
            if params and params.on_device_filter and offline() then
                return fetchOnDevicePage(self, params, title, push)
            end
            return orig(self, params, title, push)
        end)
    end)

    wrap(Catalog, "loadBookDetail", function(orig)
        return guarded("loadBookDetail", orig, function(self, book_id, ...)
            if not offline() then return orig(self, book_id, ...) end
            return bookOffline(self, book_id, orig, ...)
        end)
    end)
    wrap(Catalog, "showBookActionSheetForEntry", function(orig)
        return guarded("showBookActionSheetForEntry", orig, function(self, item)
            local book_id = item and (item.book_id or (item.book and item.book.id))
            if not book_id or not offline() then return orig(self, item) end
            if self:cachedBookDetail(book_id) then return orig(self, item) end
            -- A book from the details store: its page (the sheet is redirected to it).
            local ok_page, detail = pcall(function() return require("enhancer_book_page").detailFor(self, book_id) end)
            if ok_page and detail then return self:showBookActionSheet(detail, { allow_select = item.kind == "book" and self:bookMode() }) end
            return self:showRetry(OFFLINE, function() orig(self, item) end)
        end)
    end)
end

-- BookOrbit trims its cover folder to the newest 600 files (and 900 as a hard cap) whenever its
-- catalog has written covers; those numbers are constants inside its code. Our cover limit can be
-- far higher, so set them from it (a little above, since author portraits share the folder).
local COVER_HEADROOM = 100
function Hooks.applyCoverLimit()
    local ok, Catalog = pcall(require, "bookorbit_catalog")
    if not ok or type(Catalog) ~= "table" then return false end
    local Config = require("enhancer_config")
    local limit = Config.effective(Config.store(G_reader_settings), "cover_limit")
    local soft = limit == math.huge and math.huge or limit + COVER_HEADROOM
    local hard = limit == math.huge and math.huge or limit + COVER_HEADROOM + 300
    local found = 0
    for _i, name in ipairs({ "pruneThumbnailCache", "maybePruneThumbnailCache" }) do
        local fn = Catalog[name]
        if type(fn) == "function" then
            local index = 1
            while true do
                local upvalue = debug.getupvalue(fn, index)
                if not upvalue then break end
                if upvalue == "THUMBNAIL_CACHE_MAX_FILES" then
                    debug.setupvalue(fn, index, soft)
                    found = found + 1
                elseif upvalue == "THUMBNAIL_CACHE_HARD_FILES" then
                    debug.setupvalue(fn, index, hard)
                    found = found + 1
                end
                index = index + 1
            end
        end
    end
    if found == 0 then
        logger.warn("[enhancer] hooks: BookOrbit's cover cap not found; covers stay trimmed to its own 600")
        return false
    end
    logger.info("[enhancer] hooks: BookOrbit's cover cap set to", soft)
    return true
end

function Hooks.install()
    if Hooks.installed then return true end
    local ok, Catalog = pcall(require, "bookorbit_catalog")
    if not ok or type(Catalog) ~= "table" then
        logger.warn("[enhancer] hooks: BookOrbit plugin not found, offline hooks off")
        return false
    end
    local offline_on = require("enhancer_features").on("feat_offline_library")
    local done, err = true, nil
    if offline_on then
        done, err = pcall(install, Catalog)
    else
        logger.info("[enhancer] hooks: the offline library is switched off in Settings")
    end
    if not done then
        logger.err("[enhancer] hooks: install failed:", err)
        return false
    end
    Hooks.installed = true
    -- The book store older versions kept for On device (the library copy replaced it).
    pcall(function()
        local old = require("datastorage"):getDataDir() .. "/cache/enhancer/books.lua"
        os.remove(old); os.remove(old .. ".old")
    end)
    pcall(Hooks.applyCoverLimit)
    logger.info("[enhancer] hooks: installed on BookOrbitCatalog")
    local ok_pages, err_pages = pcall(function() require("enhancer_board_pages").install(Catalog) end)
    if not ok_pages then logger.err("[enhancer] hooks: home pages install failed:", err_pages) end
    if not offline_on then return false, "turned off in Settings" end
    return true
end

-- The BookOrbit plugin class is only reachable through an instance.
-- requestAnnotationExchange runs after a delay (the open-book annotation
-- scheduler), by which time Wi-Fi may be off, and it calls
-- willRerunWhenConnected unguarded: that prompts, or with "Turn on" shows
-- "Connecting to Wi-Fi...". Offline, skip it unless the user asked.
function Hooks.installPlugin(instance)
    if type(instance) ~= "table" then return false end
    if Hooks.plugin_installed then return true end
    local class = getmetatable(instance)
    class = class and class.__index
    if type(class) ~= "table" then return false end
    Hooks.plugin_installed = true
    local ok, err = pcall(wrap, class, "requestAnnotationExchange", function(orig)
        return guarded("requestAnnotationExchange", orig, function(self, source)
            if offline() and source ~= "diagnostics_retry" then
                logger.info("[enhancer] hooks: offline, skipped automatic highlight sync:", source)
                return
            end
            return orig(self, source)
        end)
    end)
    if not ok then logger.err("[enhancer] hooks: plugin wrap failed:", err) end
    return ok and err ~= false
end

return Hooks
