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

-- The parts whose result is shown as "N of M parts active" (enhancer_health.lua). An install that returns
-- false (its target wasn't found) or throws counts as off; one that returns nothing counts as on.
local PARTS = {
    ["faster DHCP"] = true, ["menu bar order"] = true, ["wifi join"] = true, ["light sheet"] = true,
    ["reader panel"] = true, ["offline hooks"] = true, ["book page"] = true, ["plugin hooks"] = true, ["board tiles"] = true,
    ["settings page group"] = true, ["requests widget"] = true,
}

local function try(what, fn, ...)
    local ok, result, why = pcall(fn, ...)
    if not ok then logger.err("[enhancer]", what, "failed:", result) end
    if PARTS[what] then
        local off = not ok or result == false
        require("enhancer_health").set(what, not off, off and (ok and (why or "its target wasn't found, see the log") or tostring(result)) or nil)
    end
    return ok
end

-- A part with its own switch in Settings > Enhancer: not installed when switched off (that takes effect at the next
-- start). The Health report says so.
local function tryFeature(what, key, fn, ...)
    if not require("enhancer_features").on(key) then
        logger.info("[enhancer]", what, "is switched off in Settings")
        require("enhancer_health").set(what, false, "turned off in Settings")
        return false
    end
    return try(what, fn, ...)
end

-- Every connection on the Kobo (the Wi-Fi tile, a prompt, our background sync) gets its address through
-- our script: KOReader's, minus dhcpcd's ARP probing, with the stock script as the fallback.
local fast_dhcp_installed = false
local function installFastDhcp()
    if fast_dhcp_installed then return true end
    local Device = require("device")
    local NetworkMgr = require("ui/network/manager")
    if not Device:isKobo() then return true end        -- nothing to do off the Kobo: not a failure
    if type(NetworkMgr.obtainIP) ~= "function" then return false end
    fast_dhcp_installed = true
    local stock = NetworkMgr.obtainIP
    NetworkMgr.obtainIP = function(self, ...)
        if isDisabled() then return stock(self, ...) end
        local script = "plugins/bookorbit_enhancer.koplugin/enhancer_obtain_ip.sh"
        if lfs.attributes(script, "mode") ~= "file" then return stock(self, ...) end
        return os.execute(string.format("sh '%s' '%s'", script, lfs.currentdir()))
    end
    logger.info("[enhancer] faster address lookup installed")
    return true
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
    tryFeature("faster DHCP", "feat_wifi", installFastDhcp)
    -- Before BookOrbit starts (so its menu pin is wrapped when it runs) when we load first; the install
    -- also fixes the order if BookOrbit already ran.
    tryFeature("menu bar order", "feat_menubar", function() return require("enhancer_menubar").install(require("enhancer_bo_settings").findSlot) end)
    tryFeature("wifi join", "feat_wifi", function() return require("enhancer_wifi_join").install() end)
    try("light sheet", function() return require("enhancer_light").install() end)
    try("reader panel", function() return require("enhancer_reader_hooks").install() end)
    try("offline hooks", function() return require("enhancer_bookorbit_hooks").install() end)
    try("book page", function() return require("enhancer_book_page").install(require("bookorbit_catalog")) end)
    try("wifisync attach", function() require("enhancer_wifisync").attach(self.ui) end)
    -- BookOrbit's instance may be created after ours.
    UIManager:nextTick(function()
        try("plugin hooks", function() return require("enhancer_bookorbit_hooks").installPlugin(self.ui.bookorbit) end)
        try("defaults", function() self:applyDefaults(false) end)
        tryFeature("requests widget", "feat_requests", function() return require("enhancer_requests_widget").install() end)
        try("board tiles", function() return require("enhancer_board_tiles").install() end)
        try("settings page group", function() return require("enhancer_bo_settings").install() end)
        try("version check", function() self:checkVersions() end)
    end)
    self.ui.menu:registerToMainMenu(self)
end

-- Says so, once per pair of versions, when KOReader or the BookOrbit plugin isn't the version this was built for
-- (enhancer_compat.lua), and lists it on the Health page.
function Enhancer:checkVersions()
    local Compat = require("enhancer_compat")
    local rev = require("version"):getCurrentRevision()
    local bo = self.ui and self.ui.bookorbit
    local bo_version = bo and bo.PLUGIN_VERSION
    local lines = Compat.check(rev, bo_version)
    local health = require("enhancer_health")
    health.header = Compat.header(rev, bo_version)
    if #lines == 0 then
        health.set("version check", true)
        return
    end
    logger.warn("[enhancer] versions differ from the ones built for:", table.concat(lines, " "))
    health.set("version check", false, table.concat(lines, " "))
    local store = require("enhancer_config").store(G_reader_settings)
    local key = Compat.key(rev, bo_version)
    if store.compat_seen == key then return end
    store.compat_seen = key
    local InfoMessage = require("ui/widget/infomessage")
    UIManager:show(InfoMessage:new{ text = Compat.notice(rev, bo_version), timeout = 15 })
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
end

-- BookOrbit's Home draws its Wi-Fi icon and the Offline/online line when it is built, and a connection made
-- while a sheet (Sync) or a message was over it can leave the old state on the page. Redraw it a moment after
-- the network changes, and once more after any sheet has had time to close.
local function refreshHome(ui)
    local bo = ui and ui.bookorbit
    local catalog = bo and bo.catalog_browser
    if catalog and catalog.dashboardMode and catalog:dashboardMode() then
        pcall(catalog.updateItems, catalog, nil, true)
    end
end

local function scheduleHomeRefresh(ui)
    for _i, delay in ipairs({ 2, 10 }) do
        UIManager:scheduleIn(delay, function() refreshHome(ui) end)
    end
end

-- Wi-Fi events from anywhere (the Wi-Fi tile, a menu, an app): see WifiSync.noteNetworkEvent.
for _i, name in ipairs({ "onNetworkConnecting", "onNetworkConnected", "onNetworkDisconnecting", "onNetworkDisconnected" }) do
    Enhancer[name] = function(self)
        if self.enabled then
            try("wifisync network event", require("enhancer_wifisync").noteNetworkEvent)
            if name == "onNetworkConnected" then try("wifi channel", require("enhancer_wifi_join").remember) end
            if name == "onNetworkConnected" or name == "onNetworkDisconnected" then
                try("home refresh", scheduleHomeRefresh, self.ui)
            end
        end
    end
end

function Enhancer:onResume()
    if self.enabled then try("wifisync resume", require("enhancer_wifisync").onResume) end
end

function Enhancer:onCloseWidget()
    if not self.enabled then return end
    try("wifisync detach", require("enhancer_wifisync").detach, self.ui)
end

function Enhancer:addToMainMenu(menu_items)
    menu_items.bookorbit_enhancer = require("enhancer_menu").build(self)
end

return Enhancer
