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

local Hooks = { installed = false, plugin_installed = false }

local OFFLINE = "offline"

-- Read paths: offline, these run against saved pages instead of prompting.
local READ_PATHS = {
    "loadBooks", "loadSection", "loadShelves", "loadDashboardRoot",
    "refreshCurrent", "loadAdjacentPageBook",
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

-- ------------------------------------------------------------ On device
local function localOnDeviceBooks(self, ids_csv)
    local BookStore = require("enhancer_bookstore")
    local Paging = require("enhancer_paging")
    self:refreshOnDevice()
    local ids = ids_csv and Paging.ids(ids_csv) or nil
    if not ids then
        ids = {}
        for book_id in pairs(self.on_device or {}) do table.insert(ids, book_id) end
    end
    local items = {}
    for _i, book_id in ipairs(ids) do
        local path = self:onDeviceBookPath({ id = book_id })
        if path then table.insert(items, BookStore.bookFor(book_id, path)) end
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
    return self:showRetry(OFFLINE, function() orig(self, book_id, unpack(args)) end)
end

local function install(Catalog)
    local Trapper = require("ui/trapper")
    local BookStore = require("enhancer_bookstore")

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
            if offline() then
                logger.dbg("[enhancer] hooks: offline fetch short-circuited:", text)
                return nil, OFFLINE
            end
            return orig(self, text, fn, opts)
        end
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
                if offline() and not Capabilities.cached(self.client) then
                    local s = G_reader_settings:readSetting("bookorbit_enhancer") or {}
                    local saved = s.capabilities and s.capabilities[capsKey(self.client)]
                    if saved then
                        logger.info("[enhancer] hooks: offline, reusing the saved server capabilities")
                        Capabilities.remember(self.client, saved)
                        return
                    end
                end
                return orig(self)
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
            return self:showRetry(OFFLINE, function() orig(self, item) end)
        end)
    end)

    -- Remember the books BookOrbit shows, for building On device offline.
    wrap(Catalog, "listSavePage", function(orig)
        return function(self, query, body)
            pcall(BookStore.harvest, body and body.items)
            return orig(self, query, body)
        end
    end)
    wrap(Catalog, "persistSetting", function(orig)
        return function(self, key, value)
            if key == "catalog_dashboard_cache" and type(value) == "table" then
                pcall(BookStore.harvestDashboard, value)
            end
            return orig(self, key, value)
        end
    end)
    wrap(Catalog, "showBookDetail", function(orig)
        return function(self, detail, ...)
            pcall(BookStore.harvest, { detail })
            return orig(self, detail, ...)
        end
    end)
end

function Hooks.install()
    if Hooks.installed then return true end
    local ok, Catalog = pcall(require, "bookorbit_catalog")
    if not ok or type(Catalog) ~= "table" then
        logger.warn("[enhancer] hooks: BookOrbit plugin not found, offline hooks off")
        return false
    end
    local done, err = pcall(install, Catalog)
    if not done then
        logger.err("[enhancer] hooks: install failed:", err)
        return false
    end
    Hooks.installed = true
    logger.info("[enhancer] hooks: installed on BookOrbitCatalog")
    local ok_pages, err_pages = pcall(function() require("enhancer_board_pages").install(Catalog) end)
    if not ok_pages then logger.err("[enhancer] hooks: home pages install failed:", err_pages) end
    return true
end

-- The BookOrbit plugin class is only reachable through an instance.
-- requestAnnotationExchange runs after a delay (the open-book annotation
-- scheduler), by which time Wi-Fi may be off, and it calls
-- willRerunWhenConnected unguarded: that prompts, or with "Turn on" shows
-- "Connecting to Wi-Fi...". Offline, skip it unless the user asked.
function Hooks.installPlugin(instance)
    if Hooks.plugin_installed or type(instance) ~= "table" then return end
    local class = getmetatable(instance)
    class = class and class.__index
    if type(class) ~= "table" then return end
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
end

return Hooks
