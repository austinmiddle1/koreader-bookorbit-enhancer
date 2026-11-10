local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local datetime = require("datetime")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

-- Kill switch: create <koreader data dir>/enhancer.disabled to turn everything off.
local function isDisabled()
    return lfs.attributes(DataStorage:getDataDir() .. "/enhancer.disabled", "mode") == "file"
end

local Enhancer = WidgetContainer:extend{
    name = "bookorbit_enhancer",
    is_doc_only = false,
}

local function try(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then logger.err("[enhancer]", what, "failed:", err) end
    return ok
end

function Enhancer:init()
    -- Dev-only (needs BOE_DEV_INPUT, which only emu.sh sets): kept outside the kill
    -- switch so the emulator can still be driven to test with the Enhancer off.
    require("enhancer_devinput").start()
    if isDisabled() then
        logger.warn("[enhancer] disabled by enhancer.disabled")
        return
    end
    self.enabled = true
    logger.info("[enhancer] loaded")
    try("offline hooks", function() require("enhancer_bookorbit_hooks").install() end)
    try("wifisync attach", function() require("enhancer_wifisync").attach(self.ui) end)
    -- BookOrbit's instance may be created after ours.
    UIManager:nextTick(function()
        try("plugin hooks", function() require("enhancer_bookorbit_hooks").installPlugin(self.ui.bookorbit) end)
        try("defaults", function() self:applyDefaults(false) end)
    end)
    self.ui.menu:registerToMainMenu(self)
end

-- Auto sync, Skip sync when offline and Wi-Fi "Turn on": applied once, then left to you.
function Enhancer:applyDefaults(force)
    local bo = self.ui and self.ui.bookorbit
    if not bo or type(bo.settings) ~= "table" then return nil end
    local changes = require("enhancer_defaults").apply(G_reader_settings, bo.settings, force)
    if changes and #changes > 0 then
        logger.info("[enhancer] defaults applied:", table.concat(changes, ", "))
        -- BookOrbit registered its events before Auto sync was on.
        if bo.registerEvents then try("registerEvents", bo.registerEvents, bo) end
    end
    return changes
end

function Enhancer:onSuspend()
    if not self.enabled then return end
    try("wifisync suspend", require("enhancer_wifisync").onSuspend)
    try("bookstore flush", require("enhancer_bookstore").flush)
end

function Enhancer:onResume()
    if self.enabled then try("wifisync resume", require("enhancer_wifisync").onResume) end
end

function Enhancer:onCloseWidget()
    if not self.enabled then return end
    try("wifisync detach", require("enhancer_wifisync").detach, self.ui)
    try("bookstore flush", require("enhancer_bookstore").flush)
end

local INTERVALS = { 15, 30, 60, 120 }

local function lastSyncText()
    local st = require("enhancer_wifisync").status()
    if st.running then return _("Syncing now…") end
    if not st.last_attempt then return _("Not run yet") end
    local when = datetime.secondsToDateTime(st.last_attempt)
    if st.last_result == "ok" then return T(_("Last sync: %1"), when) end
    return T(_("Last try %1 failed (%2)"), when, st.last_result or "?")
end

function Enhancer:addToMainMenu(menu_items)
    local WifiSync = require("enhancer_wifisync")
    local interval_items = {}
    for _i, minutes in ipairs(INTERVALS) do
        table.insert(interval_items, {
            text = T(_("Every %1 min"), minutes),
            checked_func = function() return WifiSync.settings().bg_sync_interval == minutes * 60 end,
            radio = true,
            callback = function() WifiSync.setInterval(minutes * 60) end,
        })
    end
    menu_items.bookorbit_enhancer = {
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
                    local msg = (d and d.action ~= "wait") and _("Syncing in the background.")
                        or T(_("Can't sync now (%1)."), d and d.reason or _("already running"))
                    UIManager:show(InfoMessage:new{ text = msg, timeout = 2 })
                end,
            },
            {
                text = _("Apply recommended settings"),
                keep_menu_open = true,
                callback = function()
                    local changes = self:applyDefaults(true)
                    local msg = not changes and _("BookOrbit isn't loaded.")
                        or (#changes == 0 and _("Already set."))
                        or T(_("Set: %1."), table.concat(changes, ", "))
                    UIManager:show(InfoMessage:new{ text = msg, timeout = 3 })
                end,
            },
            {
                text_func = lastSyncText,
                keep_menu_open = true,
                callback = function() end,
                separator = true,
            },
        },
    }
end

return Enhancer
