--[[--
Tell a person when the Wi-Fi password was wrong, instead of looping for minutes.

KOReader joins a network and waits for events from wpa_supplicant; it counts only plain "disconnected" events as
failures (four of them, ten seconds apart) and finally says "Failed to authenticate". But when the password is wrong the
supplicant says so outright: "WPA: 4-Way Handshake failed - pre-shared key may be incorrect" and "CTRL-EVENT-SSID-TEMP-
DISABLED ... reason=WRONG_KEY". This watches for those, ends the attempt at once (by handing KOReader the four failures
it waits for) and replaces its message with one that names the problem.

KOReader also saves a typed password *before* it knows it works, so a wrong one stays saved and every later connect
(the Home tile, the background sync) tries it again. A password that was new in this attempt is forgotten when it fails;
a long-saved one is not (a flaky handshake could look the same), and the message says what to do instead.
--]]
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Password = { installed = false, last = nil }

--- Pure: does this supplicant message say the password is wrong?
function Password.isWrongKey(msg)
    if type(msg) ~= "string" then return false end
    return msg:find("reason=WRONG_KEY", 1, true) ~= nil
        or msg:find("pre-shared key may be incorrect", 1, true) ~= nil
end

--- Pure: the words for a person. new_entry: the password was typed in this attempt (and was not saved before).
function Password.message(ssid, new_entry)
    if new_entry then
        return T(_("Wrong password for %1. It wasn't saved. Check it and try again."), ssid or "?")
    end
    return T(_("Couldn't join %1: the saved password may be out of date. Forget the network and enter it again."), ssid or "?")
end

local function forget(NetworkMgr, ssid)
    local saved = NetworkMgr:getAllSavedNetworks()
    if saved and saved.delSetting and ssid then
        saved:delSetting(ssid)
        saved:flush()
    end
end

function Password.install()
    if Password.installed then return true end
    local ok_client, WpaClient = pcall(require, "lj-wpaclient/wpaclient")
    local ok_net, NetworkMgr = pcall(require, "ui/network/manager")
    if not (ok_client and ok_net) or type(WpaClient) ~= "table" or type(WpaClient.__index) ~= "table"
            or type(WpaClient.__index.readEvent) ~= "function" or type(NetworkMgr.authenticateNetwork) ~= "function" then
        return false
    end

    -- Events as KOReader reads them: after a wrong-key report, the next four reads say "disconnected", which is what
    -- its loop needs to give up (it ends on the fourth).
    local orig_read = WpaClient.__index.readEvent
    WpaClient.__index.readEvent = function(self)
        local ev = orig_read(self)
        local ok, result = pcall(function()
            -- A "disconnected" event of KOReader's own event type (so its isAuthFailed() answers true).
            local function disconnected(mt)
                return setmetatable({ msg = "CTRL-EVENT-DISCONNECTED reason=wrong_password" }, mt)
            end
            if ev and Password.isWrongKey(ev.msg) then
                Password.last = { at = os.time() }
                self._enh_failures = 3          -- this read counts as the first; three more follow
                self._enh_mt = getmetatable(ev)
                return disconnected(self._enh_mt)
            end
            if ev == nil and (self._enh_failures or 0) > 0 and self._enh_mt then
                self._enh_failures = self._enh_failures - 1
                return disconnected(self._enh_mt)
            end
            return ev
        end)
        if ok and result ~= nil then return result end
        return ev
    end

    local orig_auth = NetworkMgr.authenticateNetwork
    NetworkMgr.authenticateNetwork = function(self, network, ...)
        Password.last = nil
        local new_entry = type(network) == "table" and network.psk == nil and type(network.password) == "string" and #network.password > 0
        local success, msg = orig_auth(self, network, ...)
        if not success and Password.last and os.time() - Password.last.at < 180 then
            local ssid = type(network) == "table" and network.ssid or nil
            logger.info("[enhancer] wifi password: wrong password for", ssid, new_entry and "(new entry forgotten)" or "(saved entry kept)")
            if new_entry then pcall(forget, self, ssid) end
            return false, Password.message(ssid, new_entry)
        end
        return success, msg
    end

    Password.installed = true
    logger.info("[enhancer] wifi password: wrong-password detection installed")
    return true
end

return Password
