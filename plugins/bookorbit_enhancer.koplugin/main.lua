local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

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

-- Wi-Fi events from anywhere (the Wi-Fi tile, a menu, an app): see WifiSync.noteNetworkEvent.
for _i, name in ipairs({ "onNetworkConnecting", "onNetworkConnected", "onNetworkDisconnecting", "onNetworkDisconnected" }) do
    Enhancer[name] = function(self)
        if self.enabled then try("wifisync network event", require("enhancer_wifisync").noteNetworkEvent) end
    end
end

function Enhancer:onResume()
    if self.enabled then try("wifisync resume", require("enhancer_wifisync").onResume) end
end

function Enhancer:onCloseWidget()
    if not self.enabled then return end
    try("wifisync detach", require("enhancer_wifisync").detach, self.ui)
    try("bookstore flush", require("enhancer_bookstore").flush)
end

function Enhancer:addToMainMenu(menu_items)
    menu_items.bookorbit_enhancer = require("enhancer_menu").build(self)
end

return Enhancer
