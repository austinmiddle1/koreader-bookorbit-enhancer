--[[--
Why did a Wi-Fi connection fail? KOReader says only "Connection failed" and then switches Wi-Fi off, taking the
evidence with it. This logs what wpa_supplicant and the driver say, at INFO in crash.log, at the two moments that
matter: when a connection attempt starts (what is saved) and just before a failed one is torn down (the supplicant's
state, whether the saved network was seen and on which channel, and the driver's last messages).

Only the names of networks saved on this Kobo are named; no password, key or other network's name is logged.
--]]
local logger = require("logger")

local Diag = { installed = false }

local function sh(command, max_lines)
    local pipe = io.popen(command .. " 2>&1")
    if not pipe then return {} end
    local lines = {}
    for line in pipe:lines() do
        lines[#lines + 1] = line
        if max_lines and #lines >= max_lines then break end
    end
    pipe:close()
    return lines
end

local function savedNames()
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    local names = {}
    if ok and type(NetworkMgr.getAllSavedNetworks) == "function" then
        local saved = NetworkMgr:getAllSavedNetworks()
        for ssid in pairs(saved and saved.data or {}) do names[ssid] = true end
    end
    return names
end

--- Logs the supplicant's state and the driver's last words. `why`: what moment this is.
function Diag.snapshot(why)
    local ok, err = pcall(function()
        local NetworkMgr = require("ui/network/manager")
        local iface = (type(NetworkMgr.getNetworkInterfaceName) == "function" and NetworkMgr:getNetworkInterfaceName()) or "wlan0"
        logger.info("[enhancer] wifi-diag:", why)
        local keep = { wpa_state = true, ssid = true, freq = true, key_mgmt = true, ip_address = true }
        local status = {}
        for _i, line in ipairs(sh("wpa_cli -i " .. iface .. " status", 30)) do
            local key, value = line:match("^([%w_]+)=(.*)$")
            if key and keep[key] then status[#status + 1] = key .. "=" .. value end
        end
        logger.info("[enhancer] wifi-diag: status", #status > 0 and table.concat(status, " ") or "(wpa_cli gave nothing: the supplicant isn't running)")

        local names = savedNames()
        local seen, total = {}, 0
        for _i, line in ipairs(sh("wpa_cli -i " .. iface .. " scan_results", 400)) do
            local freq, signal, flags, ssid = line:match("^%S+\t(%d+)\t(%-?%d+)\t(%S*)\t(.*)$")
            if freq then
                total = total + 1
                if names[ssid] then seen[#seen + 1] = string.format("%s freq=%s signal=%s %s", ssid, freq, signal, flags) end
            end
        end
        logger.info("[enhancer] wifi-diag: scan sees", total, "networks;", #seen > 0 and table.concat(seen, " | ") or "none of the saved ones")

        local configured = sh("wpa_cli -i " .. iface .. " list_networks", 20)
        logger.info("[enhancer] wifi-diag: supplicant has", math.max(0, #configured - 2), "configured network(s)")
        -- A network the supplicant keeps failing to join is marked [TEMP-DISABLED]: that, with the network in range, is
        -- what a wrong password looks like (the 4-way handshake fails, it scans again, and again).
        for i = 2, #configured do
            local id, ssid, _bssid, flags = configured[i]:match("^(%d+)\t([^\t]*)\t([^\t]*)\t?(.*)$")
            if id then logger.info("[enhancer] wifi-diag: configured", id, ssid, flags ~= "" and flags or "(enabled)") end
        end

        local kernel = sh("dmesg | grep -i -E 'wlan|wmt|wifi|assoc|auth|deauth|sae|cfg80211' | tail -12", 12)
        for _i, line in ipairs(kernel) do logger.info("[enhancer] wifi-diag: kernel:", line:sub(1, 200)) end
    end)
    if not ok then logger.warn("[enhancer] wifi-diag failed:", err) end
end

function Diag.install()
    if Diag.installed then return true end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok or type(NetworkMgr._abortWifiConnection) ~= "function" then return false end
    local stock_abort = NetworkMgr._abortWifiConnection
    NetworkMgr._abortWifiConnection = function(self, ...)
        Diag.snapshot("a connection attempt failed; state before Wi-Fi is switched off")
        return stock_abort(self, ...)
    end
    Diag.installed = true
    return true
end

return Diag
