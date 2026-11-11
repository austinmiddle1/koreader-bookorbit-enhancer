--[[--
Joins one of KOReader's saved Wi-Fi networks without showing anything.

On this Kobo wpa_supplicant's own config holds no network, so switching the radio on never connects by itself
(the stock restore script gives up after 15 s, ours after 60). What connects when you tap Wi-Fi in KOReader is
NetworkMgr:reconnectOrShowNetworkMenu: scan, then add the best saved network (settings/network.lua) to
wpa_supplicant and enable it. That function and authenticateNetwork put up "Scanning..." and "Authenticating..."
messages and wait; this does the same steps (ui/network/wpa_supplicant.lua) with no UI and no waiting, because
enhancer_restore_wifi.sh is already watching for the association and then gets the address.
--]]
local logger = require("logger")

local Join = {}

-- The channel each network was last connected on. A full scan of every channel takes about 17 s on this Kobo
-- (it is most of KOReader's "Scanning for networks..."); telling wpa_supplicant which channel to look on
-- (scan_freq) takes well under a second. Learned from `wpa_cli status` after each connection.
local function hints()
    if type(G_reader_settings) ~= "table" then return {} end
    local store = G_reader_settings:readSetting("bookorbit_enhancer")
    return store and store.wifi_hints or {}
end

--- Remembers the channel of the network we are connected to now (call when KOReader reports "connected").
function Join.remember()
    local NetworkMgr = require("ui/network/manager")
    local pipe = io.popen("wpa_cli -i " .. tostring(NetworkMgr.interface or "wlan0") .. " status 2>/dev/null")
    if not pipe then return end
    local text = pipe:read("*a") or ""
    pipe:close()
    local ssid, freq = text:match("\nssid=([^\n]*)"), tonumber(text:match("freq=(%d+)"))
    if not (text:find("wpa_state=COMPLETED", 1, true) and ssid and ssid ~= "" and freq) then return end
    local store = G_reader_settings:readSetting("bookorbit_enhancer") or {}
    store.wifi_hints = store.wifi_hints or {}
    if not store.wifi_hints[ssid] or store.wifi_hints[ssid].freq ~= freq then
        store.wifi_hints[ssid] = { freq = freq }
        G_reader_settings:saveSetting("bookorbit_enhancer", store)
        G_reader_settings:flush()
        logger.info("[enhancer] wifi join: remembered", ssid, "on", freq, "MHz")
    end
end

local function addNetwork(NetworkMgr, WpaClient, network)
    local wcli, err = WpaClient.new(NetworkMgr.wpa_supplicant.ctrl_interface)
    if not wcli then return false, err end
    local hex = require("ffi/sha2").bin_to_hex
    local id, why = wcli:addNetwork()
    if id == nil then wcli:close(); return false, why end
    local function fail(message)
        wcli:removeNetwork(id)
        wcli:close()
        return false, message
    end
    local reply = wcli:setNetwork(id, "ssid", hex(network.ssid))
    if reply == nil or reply == "FAIL" then return fail("ssid") end
    if network.password and #network.password == 0 then
        reply = wcli:setNetwork(id, "key_mgmt", "NONE")      -- an open network
    else
        local psk = network.psk
        if not psk then psk = hex(require("ffi/crypto").pbkdf2_hmac_sha1(network.password, network.ssid, 4096, 32)) end
        reply = wcli:setNetwork(id, "psk", psk)
    end
    if reply == nil or reply == "FAIL" then return fail("key") end
    local hint = hints()[network.ssid]
    if hint and hint.freq then wcli:setNetwork(id, "scan_freq", tostring(hint.freq)) end
    wcli:enableNetworkByID(id)
    wcli:close()
    return true
end

--- Adds every saved network to wpa_supplicant and enables it, without scanning: wpa_supplicant scans for them
--- itself and joins whichever it finds, which takes a few seconds, where KOReader's own scan-then-pick (the
--- "Scanning for networks..." message) took about 20 s on the Libra Colour. Returns how many were added.
function Join.addSaved()
    local NetworkMgr = require("ui/network/manager")
    local ok_client, WpaClient = pcall(require, "lj-wpaclient/wpaclient")
    if not ok_client or not NetworkMgr.wpa_supplicant or type(NetworkMgr.getAllSavedNetworks) ~= "function" then return 0 end
    local saved = NetworkMgr:getAllSavedNetworks()
    local data = saved and saved.data
    if type(data) ~= "table" then return 0 end
    -- Not twice: the ones wpa_supplicant already has (from an earlier call, or its own config) are left as they are.
    local have = {}
    local ok_list, configured = pcall(function() return NetworkMgr:getConfiguredNetworks() end)
    if ok_list and type(configured) == "table" then
        for _i, network in ipairs(configured) do have[network.ssid or ""] = true end
    end
    local added = 0
    local known = hints()
    local limited = next(known) ~= nil
    for ssid, network in pairs(data) do
        -- One network without a channel makes wpa_supplicant scan every channel again, so once any are known
        -- only the ones with a known channel are added here; the others are left to KOReader's own connect.
        if type(network) == "table" and network.password ~= nil and not have[ssid] and (not limited or known[ssid]) then
            local entry = { ssid = network.ssid or ssid, password = network.password, psk = network.psk }
            local ok, why = addNetwork(NetworkMgr, WpaClient, entry)
            if ok then added = added + 1 else logger.warn("[enhancer] wifi join: couldn't add", ssid, why) end
        end
    end
    return added
end

--- Joins a saved network and waits for the association, up to `seconds`. Returns its name, or nil.
function Join.quick(seconds)
    local NetworkMgr = require("ui/network/manager")
    local current = NetworkMgr:getCurrentNetwork()
    if current and current.ssid then return current.ssid end
    local added = Join.addSaved()
    logger.info("[enhancer] wifi join: added", added, "saved networks, waiting for one to connect")
    for _i = 1, seconds * 4 do
        require("ffi/util").usleep(250 * 1000)
        current = NetworkMgr:getCurrentNetwork()
        if current and current.ssid then return current.ssid end
    end
    return nil
end

--- KOReader's connect (the Wi-Fi tile, a sync that needs the network) tries this first. It stays as it was
--- if this can't connect: the stock scan, preferred-network and network-list code then runs.
function Join.install()
    if Join.installed then return true end
    local NetworkMgr = require("ui/network/manager")
    local Device = require("device")
    if not (Device:isKobo() and type(NetworkMgr.reconnectOrShowNetworkMenu) == "function" and NetworkMgr.wpa_supplicant) then return false end
    local stock = NetworkMgr.reconnectOrShowNetworkMenu
    NetworkMgr.reconnectOrShowNetworkMenu = function(self, complete_callback, interactive)
        -- Until a connection has taught us the channel (Join.remember), the scan can't be skipped: KOReader's own
        -- connect runs, and the next one is quick.
        if next(hints()) == nil then return stock(self, complete_callback, interactive) end
        local started = os.time()
        local ok, ssid = pcall(Join.quick, 20)
        if ok and ssid then
            logger.info("[enhancer] wifi join: connected to", ssid, "after", os.time() - started, "s")
            self:obtainIP()
            if complete_callback then complete_callback() end
            local UIManager = require("ui/uimanager")
            UIManager:show(require("ui/widget/infomessage"):new{
                tag = "NetworkMgr",
                text = require("ffi/util").template(require("gettext")("Connected to network %1"), ssid),
                timeout = 3,
            })
            self.wifi_toggle_long_press = nil
            return true
        end
        if not ok then logger.warn("[enhancer] wifi join: failed, using KOReader's own scan:", ssid) end
        return stock(self, complete_callback, interactive)
    end
    Join.installed = true
    logger.info("[enhancer] wifi join: connect without scanning installed")
    return true
end

--- One attempt. `tried` (a table kept for the whole connect) remembers which networks were already added, so a
--- later attempt moves on to the next one. Returns "connected", "joined", "none" or nil (wpa_supplicant isn't
--- ready yet), then the network's name or the reason.
function Join.run(tried)
    tried = tried or {}
    local NetworkMgr = require("ui/network/manager")
    local ok_client, WpaClient = pcall(require, "lj-wpaclient/wpaclient")
    if not ok_client or type(NetworkMgr.getNetworkList) ~= "function" or not NetworkMgr.wpa_supplicant then
        return "none", "no wpa_supplicant client"
    end
    local list, err = NetworkMgr:getNetworkList()
    if list and #list == 0 then list, err = NetworkMgr:getNetworkList() end  -- the first scan is sometimes empty
    if not list then return nil, err end
    for _i, network in ipairs(list) do
        if network.connected then return "connected", network.ssid end
    end
    table.sort(list, function(a, b) return (a.signal_quality or 0) > (b.signal_quality or 0) end)
    local saved = 0
    for _i, network in ipairs(list) do
        if network.password ~= nil then
            saved = saved + 1
            if not tried[network.ssid] then
                tried[network.ssid] = true
                local added, why = addNetwork(NetworkMgr, WpaClient, network)
                if added then return "joined", network.ssid end
                logger.warn("[enhancer] wifi join: couldn't add", network.ssid, why)
            end
        end
    end
    return "none", saved == 0 and "none of the saved networks is in range" or "all saved networks tried"
end

return Join
