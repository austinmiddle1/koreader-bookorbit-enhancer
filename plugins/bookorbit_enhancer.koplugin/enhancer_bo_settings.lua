--[[--
An "Enhancer" group on BookOrbit's own Settings page: which features are on, the library copy, background sync,
queued downloads, covers and clearing (Tools > BookOrbit Enhancer has the older subset), so they sit where
BookOrbit's other settings are.

BookOrbit's settings page keeps its groups in local tables (CATEGORIES, GROUPS, BODIES) that its own
functions use. We find those tables through the functions' upvalues and add a group to each, and wrap
Settings.open so taps with our own action kinds ("enh_*") reach us. Nothing in BookOrbit is copied or
edited; if the pinned version's layout ever changes, install() logs it and the group is simply missing
(Tools > BookOrbit Enhancer still has everything).
--]]
local Config = require("enhancer_config")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local BoSettings = { installed = false }


local VIEW = "enhancer"
local INTERVALS = { 15, 30, 60, 120 }          -- minutes
local PER_SYNC = { 50, 100, 250, 500, 1000, 0 } -- covers per sync (0 = as many as possible)
local COVER_LIMIT = { 600, 1000, 2000, 5000, 10000, 0 }
local QUEUE_BOOKS = { 1, 3, 5, 10, 0 }       -- queued books per sync
local QUEUE_MB = { 50, 150, 500, 0 }            -- queued megabytes per sync
local QUEUE_BATTERY = { 20, 30, 50 }            -- minimum battery percent
local REFRESH_EVERY = 3                         -- seconds, while a download is running and the group is showing

-- ------------------------------------------------------------ finding BookOrbit's tables
-- Breadth-first through the upvalues of `root` (and of the functions those hold), for tables by name.
local function findUpvalues(root, wanted)
    local found, seen, queue, head = {}, { [root] = true }, { root }, 1
    local missing = 0
    for _k in pairs(wanted) do missing = missing + 1 end
    while head <= #queue and missing > 0 do
        local fn = queue[head]
        head = head + 1
        local index = 1
        while true do
            local name, value = debug.getupvalue(fn, index)
            if not name then break end
            if wanted[name] and type(value) == "table" and not found[name] then
                found[name] = value
                missing = missing - 1
            elseif type(value) == "function" and not seen[value] then
                seen[value] = true
                queue[#queue + 1] = value
            end
            index = index + 1
        end
    end
    return found
end

-- The function and upvalue index holding a local named `name`, reached from `root`.
local function findSlot(root, name)
    local seen, queue, head = { [root] = true }, { root }, 1
    while head <= #queue do
        local fn = queue[head]
        head = head + 1
        local index = 1
        while true do
            local upname, value = debug.getupvalue(fn, index)
            if not upname then break end
            if upname == name and type(value) == "function" then return fn, index, value end
            if type(value) == "function" and not seen[value] then
                seen[value] = true
                queue[#queue + 1] = value
            end
            index = index + 1
        end
    end
    return nil
end

local function confirm(title, text, ok_label, on_ok)
    require("bookorbit_dialog_ui").confirm{ title = title, text = text, ok_label = ok_label, on_ok = on_ok }
end

BoSettings.findSlot = findSlot

-- ------------------------------------------------------------ power
-- The same choices as KOReader's Exit menu (frontend/ui/elements/common_exit_menu_table.lua), for what
-- this device can do.
local function powerChoices()
    local Device = require("device")
    local out = {}
    if Device:canSuspend() then out[#out + 1] = { id = "sleep", icon = "moon", label = _("Sleep") } end
    if Device:canRestart() then out[#out + 1] = { id = "restart", icon = "rotate-ccw", label = _("Restart KOReader") } end
    out[#out + 1] = { id = "exit", icon = "log-out", label = _("Exit KOReader") }
    if Device:canReboot() then out[#out + 1] = { id = "reboot", icon = "refresh-cw", label = _("Reboot the device") } end
    if Device:canPowerOff() then out[#out + 1] = { id = "poweroff", icon = "zap", label = _("Power off") } end
    return out
end

-- The "Exit" row at the end of the Help group, and the page it opens.
local power  -- defined below
local function exitRow(w, compact)
    local MenuUI = require("bookorbit_menu_ui")
    return MenuUI.row(w, { icon = "log-out", label = _("Exit"), sub = not compact and _("Sleep, restart, power off") or nil,
        chevron = not compact, action = { kind = "enh_exit" } })
end

local function openExitPage(plugin, catalog)
    local MenuUI, BoardUI, BoardMetrics = require("bookorbit_menu_ui"), require("bookorbit_board_ui"), require("bookorbit_board_metrics")
    local MenuPage = require("bookorbit_menu_page")
    local Geom = require("ui/geometry")
    local px = BoardMetrics.px
    local function build(page, sw, sh)
        local mx = MenuUI.mx()
        local w = sw - 2 * mx
        local iw = MenuUI.rowsIn(w)
        local rows = {}
        for _i, choice in ipairs(powerChoices()) do
            rows[#rows + 1] = MenuUI.row(iw, { icon = choice.icon, label = choice.label, action = { kind = "enh_power", what = choice.id } })
        end
        page.panel_rect = Geom:new{ x = 0, y = 0, w = sw, h = sh }
        return BoardUI.vstack({ w = sw, h = sh, pad = { px(6), mx, px(12), mx } }, {
            MenuUI.pageHeader(w, _("Exit"), { sub = _("KOReader and this device") }),
            BoardUI.space(nil, px(8)),
            MenuUI.group(w, rows),
        })
    end
    local page = MenuPage:new{
        name = "bookorbit_exit",
        build = build,
        on_action = function(pg, action)
            if type(action) == "table" and action.kind == "enh_power" then
                local fine, err = pcall(power, pg, action.what)
                if not fine then logger.err("[enhancer] exit page action failed:", err) end
            end
            return true
        end,
        plugin = plugin,
        catalog = catalog,
        gestures_data = plugin.gesturesData and plugin:gesturesData() or nil,
    }
    UIManager:show(page, "ui")
    return page
end

power = function(page, what)
    local Event = require("ui/event")
    if what == "sleep" then
        UIManager:suspend()
    elseif what == "restart" then
        confirm(_("Restart KOReader?"), _("KOReader closes and starts again."), _("Restart"), function()
            page:close()
            UIManager:broadcastEvent(Event:new("Restart"))
        end)
    elseif what == "exit" then
        confirm(_("Exit KOReader?"), _("KOReader closes."), _("Exit"), function()
            page:close()
            UIManager:broadcastEvent(Event:new("Exit"))
        end)
    elseif what == "reboot" then
        UIManager:askForReboot()
    elseif what == "poweroff" then
        UIManager:askForPowerOff()
    end
end

-- ------------------------------------------------------------ the group's body
local function modules()
    return {
        MenuUI = require("bookorbit_menu_ui"),
        BoardUI = require("bookorbit_board_ui"),
        BoardMetrics = require("bookorbit_board_metrics"),
    }
end

local function store() return Config.store(G_reader_settings) end

local function indexOf(list, value)
    for i, v in ipairs(list) do
        if v == value then return i end
    end
    return nil
end

local function limitLabel(n, short)
    if n == 0 then return short and _("All") or _("No limit") end
    if n >= 1000 and n % 1000 == 0 then return T(_("%1k"), n / 1000) end
    return tostring(n)
end

local function labels(list)
    local out = {}
    for _i, n in ipairs(list) do out[#out + 1] = limitLabel(n, true) end
    return out
end

local function visible(page)
    local view = page.stack and page.stack[#page.stack]
    return view == VIEW or (view == "root" and page.detail == VIEW)
end

-- Refreshes the group now and then while a download runs, so its progress moves.
local function watch(page)
    if page._enh_watch then return end
    page._enh_watch = true
    local function tick()
        if page.closed or not UIManager:isWidgetShown(page) then page._enh_watch = nil; return end
        local running = require("enhancer_wifisync").status().running
        if visible(page) then page:refresh() end
        if running then UIManager:scheduleIn(REFRESH_EVERY, tick) else page._enh_watch = nil end
    end
    UIManager:scheduleIn(REFRESH_EVERY, tick)
end

local function body(page, w, embedded)
    local M = modules()
    local MenuUI, BoardUI, BoardMetrics = M.MenuUI, M.BoardUI, M.BoardMetrics
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local text, vstack, space = BoardUI.text, BoardUI.vstack, BoardUI.space
    local EnhancerMenu = require("enhancer_menu")
    local WifiSync = require("enhancer_wifisync")
    local st = store()
    local status = WifiSync.status()
    local iw = MenuUI.rowsIn(w)

    -- A label, a note and a segmented control, as BookOrbit's own settings rows do.
    local function seg(label, sub, options, selected, action_for)
        local pad = px(12)
        local row = vstack({ w = iw, pad = { pad, 0, pad, 0 } }, {
            text(label, { s = 16, w = iw }),
            sub and text(sub, { s = 13, col = INK.g4, w = iw }) or false,
            space(nil, px(8)),
            MenuUI.segmented(iw, options, selected, action_for),
        })
        row._no_icon = true
        return row
    end

    local running = status.running
    local lib = require("enhancer_cache_tools").catalogStats()
    local util = require("util")
    local Features = require("enhancer_features")
    local queue_account, queue_count, queue_bytes, changes = nil, 0, 0, 0
    pcall(function()
        local Queue = require("enhancer_queue")
        local client = page.catalog and page.catalog.client or {}
        queue_account = tostring(client.server_url) .. "|" .. tostring(client.username)
        local summary = Queue.Plan.summary(Queue.list(queue_account))
        queue_count, queue_bytes = summary.count, summary.bytes
        changes = Queue.pendingCount(queue_account)
    end)

    local features = {}
    for _i, feature in ipairs(Features.LIST) do
        local needs_unmet = feature.needs and not Features.enabled(st, feature.needs)
        local sub = needs_unmet and T(_("Needs %1"), _(Features.LIST[1].label)) or _(feature.sub)
        if feature.restart and not needs_unmet then sub = sub .. " · " .. _("applies after a restart") end
        features[#features + 1] = MenuUI.row(iw, { icon = feature.icon, label = _(feature.label), sub = sub, sublines = 2, h = 58,
            toggle = Features.switch(st, feature.key), action = { kind = "enh_feature", key = feature.key, restart = feature.restart } })
    end

    -- Book requests: one row opening the requests pages (hidden when the feature is off).
    local requests = false
    if Features.enabled(st, "feat_requests") then
        pcall(function()
            local Api = require("enhancer_requests_api")
            local client = page.catalog and page.catalog.client
            local who = client and Api.signedIn(client) and T(_("Signed in as %1"), Api.username(client) or "?") or _("Sign in to ask for books")
            requests = MenuUI.row(iw, { icon = "book-heart", label = _("Book requests"), sub = who, sublines = 2, chevron = true,
                action = { kind = "enh_requests" } })
        end)
    end

    -- What waits for the next sync, and the limits on queued downloads.
    local parts = {}
    if queue_count > 0 then parts[#parts + 1] = queue_count == 1 and _("1 book queued") or T(_("%1 books queued"), queue_count) end
    if changes > 0 then parts[#parts + 1] = changes == 1 and _("1 change to send") or T(_("%1 changes to send"), changes) end
    local queued = {
        MenuUI.row(iw, { icon = "clock", label = #parts > 0 and table.concat(parts, " · ") or _("Nothing queued"),
            sub = queue_count > 0 and T(_("%1 · tap to see or cancel books"), util.getFriendlySize(queue_bytes) or "0 B")
                or _("Queue a book from its page while offline"),
            sublines = 2, h = 52, chevron = queue_count > 0, action = queue_count > 0 and { kind = "enh_queue" } or nil }),
        queue_count > 0 and MenuUI.row(iw, { icon = running and "refresh-cw" or "download",
            label = running and _("Stop downloading") or _("Download the queue now"),
            sub = (not running) and _("Ignores the per-sync limits below") or nil,
            chevron = not running, action = { kind = running and "enh_stop" or "enh_queue_now" } }) or false,
        seg(_("Books per sync"), _("The most queued books one sync downloads"), labels(QUEUE_BOOKS),
            indexOf(QUEUE_BOOKS, Config.get(st, "queue_books")), function(index) return { kind = "enh_set", key = "queue_books", value = QUEUE_BOOKS[index] } end),
        seg(_("Size per sync"), _("The most megabytes one sync downloads"), labels(QUEUE_MB),
            indexOf(QUEUE_MB, Config.get(st, "queue_mb")), function(index) return { kind = "enh_set", key = "queue_mb", value = QUEUE_MB[index] } end),
        MenuUI.row(iw, { icon = "zap", label = _("Only while charging"), sub = _("Queued books wait for the charger"), sublines = 2,
            toggle = Config.get(st, "queue_charging_only"), action = { kind = "enh_toggle", key = "queue_charging_only" } }),
        seg(_("Minimum battery"), _("Percent, when not charging"), labels(QUEUE_BATTERY),
            indexOf(QUEUE_BATTERY, Config.get(st, "queue_min_battery")), function(index) return { kind = "enh_set", key = "queue_min_battery", value = QUEUE_BATTERY[index] } end),
        MenuUI.row(iw, { icon = "download", label = _("Store book pages while syncing"),
            sub = _("Descriptions and details for offline book pages"), sublines = 2,
            toggle = Config.get(st, "details_fill"), action = { kind = "enh_toggle", key = "details_fill" } }),
    }
    local library = {
        MenuUI.row(iw, {
            icon = "download",
            label = lib and T(_("%1 books copied"), EnhancerMenu.thousands(lib.books)) or _("No library copy yet"),
            sub = lib and T(_("%1 · updated %2"), util.getFriendlySize(lib.bytes) or "0 B", MenuUI.ago(lib.at) or _("never"))
                or _("Run a sync or Download everything"),
        }),
        MenuUI.row(iw, { icon = "refresh-cw", label = EnhancerMenu.lastSyncText(), sublines = 2, h = 52 }),
        MenuUI.row(iw, {
            icon = running and "refresh-cw" or "download",
            label = running and _("Stop downloading") or _("Download everything now"),
            sub = (not running) and _("Copy the whole library and every cover. Takes a few minutes.") or nil,
            sublines = 2, chevron = not running, action = { kind = running and "enh_stop" or "enh_everything" },
        }),
    }

    local interval_minutes = math.floor((WifiSync.settings().bg_sync_interval or 1800) / 60)
    local sync = {
        MenuUI.row(iw, { icon = "refresh-cw", label = _("Sync in the background"),
            sub = _("Wi-Fi comes on quietly, syncs, and goes off again"), sublines = 2,
            toggle = WifiSync.settings().bg_sync == true, action = { kind = "enh_bg" } }),
        seg(_("How often"), _("Minutes between background syncs"), { "15", "30", "60", "120" },
            indexOf(INTERVALS, interval_minutes), function(index) return { kind = "enh_interval", value = INTERVALS[index] } end),
        MenuUI.row(iw, { icon = "download", label = _("Download covers while syncing"),
            toggle = Config.get(st, "prefetch_covers"), action = { kind = "enh_covers" } }),
    }

    local per_sync, cover_limit = Config.get(st, "prefetch_per_sync"), Config.get(st, "cover_limit")
    local covers = {
        seg(_("Covers per sync"),
            indexOf(PER_SYNC, per_sync) and _("The most new covers one sync downloads")
                or T(_("Custom: %1. The most new covers one sync downloads"), per_sync),
            labels(PER_SYNC), indexOf(PER_SYNC, per_sync), function(index) return { kind = "enh_set", key = "prefetch_per_sync", value = PER_SYNC[index] } end),
        seg(_("Cover cache limit"),
            (indexOf(COVER_LIMIT, cover_limit) and "" or T(_("Custom: %1. "), cover_limit)) .. EnhancerMenu.coversText(),
            labels(COVER_LIMIT), indexOf(COVER_LIMIT, cover_limit), function(index) return { kind = "enh_set", key = "cover_limit", value = COVER_LIMIT[index] } end),
    }

    local clear = {
        MenuUI.row(iw, { icon = "trash", label = _("Clear covers…"), chevron = true, action = { kind = "enh_clear_covers" } }),
        MenuUI.row(iw, { icon = "trash", label = _("Clear library copy…"),
            sub = _("Browsing, search and book pages offline stop until the next syncs copy them again"), sublines = 2, chevron = true, action = { kind = "enh_clear_library" } }),
    }

    if running then watch(page) end
    return {
        embedded and text(_("Enhancer"), { s = 18, b = true, w = w }) or false,
        embedded and space(nil, px(12)) or false,
        MenuUI.section(w, _("Features"), MenuUI.group(w, features, { inset = 0 })),
        space(nil, px(16)),
        MenuUI.section(w, _("Library copy"), MenuUI.group(w, library, { inset = 0 })),
        space(nil, px(16)),
        MenuUI.section(w, _("Background sync"), MenuUI.group(w, sync, { inset = 0 })),
        space(nil, px(16)),
        MenuUI.section(w, _("Queued downloads"), MenuUI.group(w, queued, { inset = 0 })),
        space(nil, px(16)),
        requests and MenuUI.section(w, _("Book requests"), MenuUI.group(w, { requests, MenuUI.row(iw, { icon = "download", label = _("Download fulfilled requests"),
            sub = _("A requested book joins the download queue when it arrives"), sublines = 2,
            toggle = Config.get(st, "requests_auto_queue"), action = { kind = "enh_toggle", key = "requests_auto_queue" } }) }, { inset = 0 })) or false,
        requests and space(nil, px(16)) or false,
        MenuUI.section(w, _("Covers"), MenuUI.group(w, covers, { inset = 0 })),
        space(nil, px(16)),
        MenuUI.section(w, _("Clear"), MenuUI.group(w, clear, { inset = 0 })),
        space(nil, px(16)),
        MenuUI.section(w, _("Health"), MenuUI.group(w, { MenuUI.row(iw, { icon = "activity", label = _("Enhancer parts"),
            sub = require("enhancer_health").summary(), chevron = true, action = { kind = "enh_health" } }) }, { inset = 0 })),
    }
end

local function summary()
    local ok, text = pcall(function()
        local on, total = require("enhancer_features").count(store())
        local lib = require("enhancer_cache_tools").catalogStats()
        local features = T(_("%1 of %2 features on"), on, total)
        if not lib then return features end
        return features .. " · " .. T(_("%1 books copied"), require("enhancer_menu").thousands(lib.books))
    end)
    return ok and text or ""
end

-- ------------------------------------------------------------ actions
local function save() pcall(function() G_reader_settings:flush() end) end

local function startEverything(page)
    local WifiSync = require("enhancer_wifisync")
    local d = WifiSync.syncNow(true)
    if not (d and d.action ~= "wait") then
        local why = d and d.reason or "busy"
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
            text = why == "wifi_busy" and _("Wi-Fi is being used right now. Try again in a minute.")
                or why == "low_battery" and _("Battery is too low to start.")
                or why == "logged_out" and _("Sign in to BookOrbit first.")
                or why == "no_saved_network" and _("Connect to a Wi-Fi network first: Network > Wi-Fi connection in the top menu.")
                or T(_("Can't start now (%1)."), why),
            timeout = 5,
        })
    end
    page:refresh()
end

local function handle(page, action)
    local kind = action.kind
    local WifiSync = require("enhancer_wifisync")
    local st = store()
    if kind == "enh_health" then
        require("bookorbit_dialog_ui").confirm{ title = _("Enhancer parts"), text = require("enhancer_health").report(),
            ok_label = _("Close"), on_ok = function() end }
    elseif kind == "enh_home_default" then
        confirm(_("Use the Enhancer's Home layout?"), _("Your Home pages are replaced with the Enhancer's four pages (Home, Insights, Library, Decor)."), _("Replace"), function()
            local fine, err = pcall(function()
                local board = require("enhancer_defaults").board()
                page.plugin:applyBoardSetting(page.catalog, function() return board end)
            end)
            if not fine then logger.err("[enhancer] settings page: Home layout reset failed:", err) end
            page:refresh()
        end)
    elseif kind == "enh_queue" then
        local client = page.catalog and page.catalog.client or {}
        require("enhancer_queue_page").open(page.plugin, page.catalog, tostring(client.server_url) .. "|" .. tostring(client.username))
    elseif kind == "enh_requests" then
        require("enhancer_requests_page").open(page.plugin, page.catalog, page)
    elseif kind == "enh_queue_now" then
        local d = WifiSync.syncNow(false, true)
        if not (d and d.action ~= "wait") then
            local why = d and d.reason or "busy"
            UIManager:show(require("ui/widget/infomessage"):new{
                text = why == "wifi_busy" and _("Wi-Fi is being used right now. Try again in a minute.")
                    or why == "low_battery" and _("Battery is too low to start.")
                    or why == "logged_out" and _("Sign in to BookOrbit first.")
                    or why == "no_saved_network" and _("Connect to a Wi-Fi network first: Network > Wi-Fi connection in the top menu.")
                    or T(_("Can't start now (%1)."), why),
                timeout = 5 })
        end
        page:refresh()
    elseif kind == "enh_feature" or kind == "enh_toggle" then
        Config.set(st, action.key, not Config.get(st, action.key))
        save()
        if action.restart then
            UIManager:show(require("ui/widget/infomessage"):new{ text = _("This applies after KOReader restarts (Settings > Exit > Restart)."), timeout = 4 })
        end
        page:refresh()
    elseif kind == "enh_exit" then
        openExitPage(page.plugin, page.catalog)
    elseif kind == "enh_everything" then
        confirm(_("Copy the whole library?"),
            _("Copies the books, Series, Authors and search data and downloads every cover. This ignores the per-sync limits, can take several minutes, and uses Wi-Fi and battery the whole time."),
            _("Download"), function() startEverything(page) end)
    elseif kind == "enh_stop" then
        WifiSync.cancel()
        page:refresh()
    elseif kind == "enh_bg" then
        WifiSync.setEnabled(WifiSync.settings().bg_sync ~= true)
        page:refresh()
    elseif kind == "enh_interval" then
        WifiSync.setInterval(action.value * 60)
        page:refresh()
    elseif kind == "enh_covers" then
        Config.set(st, "prefetch_covers", not Config.get(st, "prefetch_covers"))
        save()
        page:refresh()
    elseif kind == "enh_set" then
        Config.set(st, action.key, action.value)
        if action.key == "cover_limit" then pcall(function() require("enhancer_bookorbit_hooks").applyCoverLimit() end) end
        save()
        page:refresh()
    elseif kind == "enh_clear_covers" then
        confirm(_("Clear covers?"), _("Remove every saved cover. They download again when you browse, or during sync."), _("Clear"), function()
            pcall(function() require("enhancer_cache_tools").clearCovers() end)
            pcall(function()
                local catalog = page.catalog
                if catalog and catalog.resetThumbnailMemo then catalog:resetThumbnailMemo() end
            end)
            page:refresh()
        end)
    elseif kind == "enh_clear_library" then
        confirm(_("Clear the library copy?"), _("Browsing and search offline stop working until the next sync (or Download everything) copies it again."), _("Clear"), function()
            pcall(function() require("enhancer_cache_tools").clearCatalog() end)
            page:refresh()
        end)
    end
end

-- ------------------------------------------------------------ install
function BoSettings.install()
    if BoSettings.installed then return true end
    local ok, SettingsPage = pcall(require, "bookorbit_settings_page")
    if not ok or type(SettingsPage) ~= "table" or type(SettingsPage.open) ~= "function" then
        logger.warn("[enhancer] settings page: BookOrbit's settings page not found, group not added")
        return false
    end
    local tables = findUpvalues(SettingsPage.open, { CATEGORIES = true, GROUPS = true, BODIES = true })
    if not (tables.CATEGORIES and tables.GROUPS and tables.BODIES) then
        logger.warn("[enhancer] settings page: BookOrbit's settings tables not found, group not added")
        return false
    end
    table.insert(tables.CATEGORIES, 3, {
        id = VIEW, icon = "sparkles", label = function() return _("Enhancer") end, sub = summary,
    })
    table.insert(tables.GROUPS, VIEW)
    tables.BODIES[VIEW] = body

    -- BookOrbit's Home group gets a row for the Enhancer's layout, below its own.
    local home_body = tables.BODIES.home
    if type(home_body) == "function" then
        tables.BODIES.home = function(page, w, embedded)
            local items = home_body(page, w, embedded)
            local fine, extra = pcall(function()
                local MenuUI, BoardUI = require("bookorbit_menu_ui"), require("bookorbit_board_ui")
                local px = require("bookorbit_board_metrics").px
                local row = MenuUI.row(MenuUI.rowsIn(w), { icon = "layout-grid", label = _("Enhancer's Home layout"),
                    sub = _("Home, Insights, Library and Decor pages"), sublines = 2, chevron = true, action = { kind = "enh_home_default" } })
                return { BoardUI.space(nil, px(16)), MenuUI.section(w, _("Enhancer"), MenuUI.group(w, { row })) }
            end)
            if fine then
                for _i, item in ipairs(extra) do items[#items + 1] = item end
            else
                logger.err("[enhancer] settings page: Home row failed:", extra)
            end
            return items
        end
    end

    -- An Exit row at the end of the Help group (the one whose first row opens Sync status), on the root
    -- page and in the list beside the groups. The group is built inside settingsList, so for the length of
    -- that call MenuUI.group adds the row.
    local holder, index, list = findSlot(SettingsPage.open, "settingsList")
    if holder then
        debug.setupvalue(holder, index, function(page, w, compact)
            local MenuUI = require("bookorbit_menu_ui")
            local group = MenuUI.group
            MenuUI.group = function(gw, rows, o)
                local first = rows and rows[1]
                if first and type(first.action) == "table" and first.action.kind == "status" then
                    local fine, row = pcall(exitRow, MenuUI.rowsIn(gw), compact)
                    if fine then rows[#rows + 1] = row else logger.err("[enhancer] settings page: Exit row failed:", row) end
                end
                return group(gw, rows, o)
            end
            local ok_list, items = pcall(list, page, w, compact)
            MenuUI.group = group
            if not ok_list then error(items, 0) end
            return items
        end)
    else
        logger.warn("[enhancer] settings page: Settings list not found, Exit row not added")
    end

    local orig_open = SettingsPage.open
    SettingsPage.open = function(...)
        local page = orig_open(...)
        if type(page) == "table" and type(page.on_action) == "function" then
            local base = page.on_action
            page.on_action = function(pg, action, ...)
                if type(action) == "table" and type(action.kind) == "string" and action.kind:sub(1, 4) == "enh_" then
                    local fine, err = pcall(handle, pg, action)
                    if not fine then logger.err("[enhancer] settings page action failed:", err) end
                    return true
                end
                return base(pg, action, ...)
            end
        end
        return page
    end
    BoSettings.installed = true
    logger.info("[enhancer] settings page: Enhancer group added")
    return true
end

return BoSettings
