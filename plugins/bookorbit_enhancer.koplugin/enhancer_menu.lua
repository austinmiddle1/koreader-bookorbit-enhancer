--[[--
The plugin's settings menu: KOReader's top menu > Tools > BookOrbit Enhancer.
Spec: docs/spec/offline-cache-and-settings.md.
--]]
local ConfirmBox = require("ui/widget/confirmbox")
local Config = require("enhancer_config")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local Menu = {}

local SYNC_INTERVALS = { 15, 30, 60, 120 }
local AVG_COVER_KB = 63   -- measured on a real library; only for the "about N MB" hints

local function say(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 3 })
end

local function settings()
    return Config.store(G_reader_settings)
end

local function lastSyncText()
    local st = require("enhancer_wifisync").status()
    if st.running and st.everything then
        local p = st.progress
        if not p then return _("Downloading everything… starting") end
        if p.phase == "covers" then
            return T(_("Downloading everything… covers %1 of %2"), p.covers or 0, p.total or 0)
        end
        if p.phase == "queue" then
            return T(_("Downloading everything… queued books %1 of %2"), (p.done or 0) + 1, p.total or 0)
        end
        if p.phase == "details" then
            return T(_("Downloading everything… book details %1 of %2"), p.done or 0, p.total or 0)
        end
        return _("Downloading everything… copying the library")
    end
    if st.running and st.queue_only then
        local p = st.progress
        if p and p.phase == "queue" then return T(_("Downloading queued books… %1 of %2"), (p.done or 0) + 1, p.total or 0) end
        return _("Downloading queued books…")
    end
    if st.running then return _("Syncing now…") end
    if not st.last_attempt then return _("Not run yet") end
    local when = datetime.secondsToDateTime(st.last_attempt)
    if st.last_result == "ok" then return T(_("Last sync: %1"), when) end
    return T(_("Last try %1 failed (%2)"), when, st.last_result or "?")
end

local function applyCoverLimit()
    pcall(function() require("enhancer_bookorbit_hooks").applyCoverLimit() end)
end

-- BookOrbit's open catalog remembers which covers were missing; tell it to look again.
local function refreshCatalogCovers(enhancer)
    pcall(function()
        local catalog = enhancer.ui.bookorbit.catalog_browser
        if catalog and catalog.resetThumbnailMemo then catalog:resetThumbnailMemo() end
    end)
end

local function refresh(touchmenu)
    if touchmenu then pcall(touchmenu.updateItems, touchmenu) end
end

-- ---------------------------------------------------------- limits
local function thousands(n)
    local s = tostring(n)
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function mb(n, kb)
    local bytes = n * kb * 1000
    return util.getFriendlySize(bytes) or "0 B"
end

-- What a value of each limit reads as in the menu.
local LABELS = {
    prefetch_per_sync = function(n)
        if n == Config.UNLIMITED then return _("as many as possible") end
        return T(_("%1 covers"), thousands(n))
    end,
    cover_limit = function(n)
        if n == Config.UNLIMITED then return _("no limit") end
        return T(_("%1 covers (about %2)"), thousands(n), mb(n, AVG_COVER_KB))
    end,
}

local STEPS = { prefetch_per_sync = 10, cover_limit = 100 }

-- One limit: presets, "No limit", and "Custom…" (any whole number in range).
local function limitMenu(key, title, after)
    local function set(value, touchmenu)
        Config.set(settings(), key, value)
        if after then after() end
        refresh(touchmenu)
    end
    local items = {}
    for _i, value in ipairs(Config.PRESETS[key]) do
        table.insert(items, {
            text = LABELS[key](value),
            checked_func = function() return Config.get(settings(), key) == value end,
            radio = true,
            callback = function(touchmenu) set(value, touchmenu) end,
        })
    end
    table.insert(items, {
        text = _("No limit"),
        checked_func = function() return Config.get(settings(), key) == Config.UNLIMITED end,
        radio = true,
        callback = function(touchmenu) set(Config.UNLIMITED, touchmenu) end,
    })
    table.insert(items, {
        text_func = function()
            local current = Config.get(settings(), key)
            if current ~= Config.UNLIMITED and not Config.isPreset(key, current) then
                return T(_("Custom: %1"), LABELS[key](current))
            end
            return _("Custom…")
        end,
        checked_func = function()
            local current = Config.get(settings(), key)
            return current ~= Config.UNLIMITED and not Config.isPreset(key, current)
        end,
        radio = true,
        keep_menu_open = true,
        callback = function(touchmenu)
            local SpinWidget = require("ui/widget/spinwidget")
            local current = Config.get(settings(), key)
            local range = Config.RANGES[key]
            UIManager:show(SpinWidget:new{
                title_text = title,
                value = current == Config.UNLIMITED and Config.DEFAULTS[key] or current,
                value_min = range.min,
                value_max = range.max,
                value_step = STEPS[key],
                value_hold_step = STEPS[key] * 10,
                default_value = Config.DEFAULTS[key],
                ok_text = _("Set"),
                callback = function(spin) set(spin.value, touchmenu) end,
            })
        end,
    })
    return items
end

local function limitEntry(key, title, short, after)
    return {
        text_func = function()
            local value = Config.get(settings(), key)
            return T(_("%1: %2"), short, value == Config.UNLIMITED and _("no limit") or thousands(value))
        end,
        sub_item_table = limitMenu(key, title, after),
    }
end

-- ---------------------------------------------------------- status and the cache menu
local function nowText()
    local ok, st = pcall(function() return require("enhancer_cache_tools").stats() end)
    if not ok then return _("Couldn't read the cache") end
    return T(_("Covers: %1 (%2)"), thousands(st.covers), util.getFriendlySize(st.cover_bytes) or "0 B")
end

local function libraryText()
    local lib = require("enhancer_cache_tools").catalogStats()
    if not lib then return _("Library copy: none yet") end
    local when = lib.at and require("datetime").secondsToDateTime(lib.at)
    local text = T(_("Library copy: %1 books (%2)"), thousands(lib.books), util.getFriendlySize(lib.bytes) or "0 B")
    return when and (text .. T(_(", updated %1"), when)) or text
end
Menu.libraryText = libraryText

Menu.lastSyncText = lastSyncText
Menu.coversText = nowText
Menu.thousands = thousands

local function lastCoversText()
    local last = settings().prefetch_last
    if not last then return _("Covers: not downloaded yet") end
    local when = datetime.secondsToDateTime(last.at)
    if last.skipped == "full" then return T(_("Covers %1: cache is full"), when) end
    if last.skipped == "no_fork" then return T(_("Covers %1: can't download in the background"), when) end
    if last.error then return T(_("Covers %1: stopped (%2)"), when, tostring(last.error)) end
    local text = T(_("Covers %1: %2 new"), when, last.downloaded or 0)
    if last.failed and last.failed > 0 then text = text .. T(_(", %1 failed"), last.failed) end
    return text
end

local function cacheMenu(enhancer)
    local function confirm(touchmenu, text, ok_text, action)
        UIManager:show(ConfirmBox:new{
            text = text,
            ok_text = ok_text,
            ok_callback = function()
                local ok, n = pcall(action)
                if ok then
                    refreshCatalogCovers(enhancer)
                    refresh(touchmenu)  -- the "Now: ..." line should show the new numbers
                    say(T(_("Removed %1."), n))
                else
                    logger.err("[enhancer] clearing the cache failed:", n)
                    say(_("Couldn't clear that."))
                end
            end,
        })
    end
    local WifiSync = require("enhancer_wifisync")
    return {
        {
            text = _("Download everything now…"),
            enabled_func = function() return not WifiSync.status().running end,
            keep_menu_open = true,
            callback = function(touchmenu)
                UIManager:show(ConfirmBox:new{
                    text = _("Copy the whole library (books, Series, Authors, search) and download every cover now?\n\nThis ignores the per-sync limits, can take several minutes, and uses Wi-Fi and battery the whole time. Keep the Kobo awake until it finishes, or tap Stop in this menu."),
                    ok_text = _("Download"),
                    ok_callback = function()
                        local d = WifiSync.syncNow(true)
                        if d and d.action ~= "wait" then
                            say(_("Downloading everything in the background. Open this menu to see progress."), 5)
                        else
                            local why = d and d.reason or "busy"
                            say(why == "wifi_busy" and _("Wi-Fi is being used right now. Try again in a minute.")
                                or why == "low_battery" and _("Battery is too low to start.")
                                or why == "logged_out" and _("Sign in to BookOrbit first.")
                                or T(_("Can't start now (%1)."), why), 5)
                        end
                        refresh(touchmenu)
                    end,
                })
            end,
        },
        {
            text = _("Stop downloading"),
            enabled_func = function() return WifiSync.status().running end,
            keep_menu_open = true,
            callback = function(touchmenu)
                say(WifiSync.cancel() and _("Stopped.") or _("Nothing is running."), 2)
                refresh(touchmenu)
            end,
            separator = true,
        },
        {
            text = _("Download covers during sync"),
            checked_func = function() return Config.get(settings(), "prefetch_covers") end,
            callback = function()
                Config.set(settings(), "prefetch_covers", not Config.get(settings(), "prefetch_covers"))
            end,
        },
        limitEntry("prefetch_per_sync", _("Covers per sync"), _("Covers per sync")),
        limitEntry("cover_limit", _("Cover cache limit"), _("Cover cache limit"), applyCoverLimit),
        { text_func = nowText, keep_menu_open = true, callback = function() end },
        { text_func = libraryText, keep_menu_open = true, callback = function() end },
        { text_func = lastCoversText, keep_menu_open = true, callback = function() end, separator = true },
        {
            text = _("Clear covers…"),
            keep_menu_open = true,
            callback = function(touchmenu)
                confirm(touchmenu, _("Remove every saved cover? They download again when you browse, or during sync."),
                    _("Clear"), function() return T(_("%1 covers"), require("enhancer_cache_tools").clearCovers()) end)
            end,
        },
        {
            text = _("Clear library copy…"),
            keep_menu_open = true,
            callback = function(touchmenu)
                confirm(touchmenu, _("Remove the offline copy of the library? Browsing and search offline stop working until the next sync (or Download everything) copies it again."),
                    _("Clear"), function() return T(_("%1 files"), require("enhancer_cache_tools").clearCatalog()) end)
            end,
        },
    }
end

--- The "BookOrbit Enhancer" entry for the Tools menu. `enhancer` is the plugin instance.
function Menu.build(enhancer)
    local WifiSync = require("enhancer_wifisync")
    local interval_items = {}
    for _i, minutes in ipairs(SYNC_INTERVALS) do
        table.insert(interval_items, {
            text = T(_("Every %1 min"), minutes),
            checked_func = function() return WifiSync.settings().bg_sync_interval == minutes * 60 end,
            radio = true,
            callback = function() WifiSync.setInterval(minutes * 60) end,
        })
    end
    return {
        text = _("BookOrbit Enhancer"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Background sync"),
                checked_func = function() return WifiSync.settings().bg_sync end,
                callback = function() WifiSync.setEnabled(not WifiSync.settings().bg_sync) end,
            },
            {
                text_func = function()
                    return T(_("Sync interval: %1 min"), math.floor(WifiSync.settings().bg_sync_interval / 60))
                end,
                sub_item_table = interval_items,
            },
            {
                text = _("Sync now"),
                keep_menu_open = true,
                callback = function()
                    local d = WifiSync.syncNow()
                    say((d and d.action ~= "wait") and _("Syncing in the background.")
                        or T(_("Can't sync now (%1)."), d and d.reason or _("already running")), 2)
                end,
            },
            { text_func = lastSyncText, keep_menu_open = true, callback = function() end, separator = true },
            {
                text_func = function() return T(_("Enhancer parts: %1"), require("enhancer_health").summary()) end,
                keep_menu_open = true,
                callback = function()
                    say(require("enhancer_health").fullReport(), 12)
                end,
            },
            {
                text = _("Offline cache"),
                sub_item_table_func = function() return cacheMenu(enhancer) end,
            },
            {
                text = _("Same tile style for clock and Continue reading"),
                help_text = _("BookOrbit's Home draws the clock and the Continue reading tile with a dark fill. This gives them the same look as the other tiles. Takes effect the next time Home is drawn."),
                checked_func = function() return Config.get(settings(), "plain_tiles") end,
                callback = function()
                    Config.set(settings(), "plain_tiles", not Config.get(settings(), "plain_tiles"))
                end,
            },
            {
                text = _("Reading panel instead of KOReader's menus"),
                help_text = _("While reading, tapping the top or bottom of the page opens one Kobo-style panel (text size, line spacing, margins, progress) instead of KOReader's two menus. All the stock menus stay one tap away under the ⋯ button."),
                checked_func = function() return Config.get(settings(), "reader_panel") end,
                callback = function()
                    Config.set(settings(), "reader_panel", not Config.get(settings(), "reader_panel"))
                end,
            },
            {
                text = _("Reset Home layout…"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("Replace your BookOrbit Home pages with the Enhancer's layout (Home, Insights, Library, Decor)? Your current pages are replaced."),
                        ok_text = _("Reset"),
                        ok_callback = function()
                            local ok, err = pcall(function()
                                local bo = enhancer.ui.bookorbit
                                local board = require("enhancer_defaults").board()
                                bo:applyBoardSetting(bo.catalog_browser, function() return board end)
                            end)
                            if ok then say(_("Home layout reset.")) else
                                logger.err("[enhancer] reset Home layout failed:", err)
                                say(_("Couldn't reset the Home layout."))
                            end
                        end,
                    })
                end,
            },
            {
                text = _("Apply recommended settings"),
                keep_menu_open = true,
                callback = function()
                    local changes = enhancer:applyDefaults(true)
                    say(not changes and _("BookOrbit isn't loaded.")
                        or (#changes == 0 and _("Already set."))
                        or T(_("Set: %1."), table.concat(changes, ", ")))
                end,
            },
        },
    }
end

return Menu
