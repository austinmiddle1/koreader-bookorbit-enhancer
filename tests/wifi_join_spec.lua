package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path

local calls
local function stub(list)
    calls = {}
    package.loaded["logger"] = { info = function() end, warn = function() end }
    package.loaded["ffi/sha2"] = { bin_to_hex = function(s) return "hex(" .. s .. ")" end }
    package.loaded["ffi/crypto"] = { pbkdf2_hmac_sha1 = function(pw, ssid) return pw .. "@" .. ssid end }
    package.loaded["lj-wpaclient/wpaclient"] = {
        new = function()
            local c = {}
            function c:addNetwork() calls[#calls + 1] = "add"; return "7" end
            function c:setNetwork(_, key, value) calls[#calls + 1] = key .. "=" .. value; return "OK" end
            function c:removeNetwork() calls[#calls + 1] = "remove" end
            function c:enableNetworkByID() calls[#calls + 1] = "enable" end
            function c:close() end
            return c
        end,
    }
    package.loaded["ui/network/manager"] = {
        wpa_supplicant = { ctrl_interface = "x" },
        getNetworkList = function() return list end,
    }
    package.loaded["enhancer_wifi_join"] = nil
    return require("enhancer_wifi_join")
end

describe("wifi join", function()
    it("does nothing when a network is already connected", function()
        local Join = stub({ { ssid = "Home", connected = true, signal_quality = 90 } })
        assert.are.equal("connected", (Join.run({})))
        assert.are.equal(0, #calls)
    end)

    it("adds the strongest saved network, with a key made from its password", function()
        local Join = stub({
            { ssid = "Cafe", signal_quality = 95 },                       -- not saved
            { ssid = "ExampleNet", signal_quality = 40, password = "pw" },
            { ssid = "Guest", signal_quality = 70, password = "secret" },
        })
        local status, ssid = Join.run({})
        assert.are.equal("joined", status)
        assert.are.equal("Guest", ssid)
        assert.are.same({ "add", "ssid=hex(Guest)", "psk=hex(secret@Guest)", "enable" }, calls)
    end)

    it("an open saved network gets no key", function()
        local Join = stub({ { ssid = "Open", signal_quality = 50, password = "" } })
        assert.are.equal("joined", (Join.run({})))
        assert.are.same({ "add", "ssid=hex(Open)", "key_mgmt=NONE", "enable" }, calls)
    end)

    it("moves on to the next saved network on a later attempt", function()
        local list = {
            { ssid = "A", signal_quality = 80, password = "a" },
            { ssid = "B", signal_quality = 60, password = "b" },
        }
        local Join = stub(list)
        local tried = {}
        assert.are.equal("A", select(2, Join.run(tried)))
        assert.are.equal("B", select(2, Join.run(tried)))
        assert.are.equal("none", (Join.run(tried)))
    end)

    it("says so when none of the saved networks is in range", function()
        local Join = stub({ { ssid = "Stranger", signal_quality = 90 } })
        local status, why = Join.run({})
        assert.are.equal("none", status)
        assert.is_truthy(why:find("in range"))
    end)

    it("reports nil while wpa_supplicant isn't ready", function()
        local Join = stub(nil)
        package.loaded["ui/network/manager"].getNetworkList = function() return nil, "no socket" end
        assert.is_nil((Join.run({})))
    end)

    it("adds every saved network without scanning, skipping ones wpa_supplicant already has", function()
        local Join = stub(nil)
        local scanned = false
        package.loaded["ui/network/manager"].getNetworkList = function() scanned = true end
        package.loaded["ui/network/manager"].getAllSavedNetworks = function()
            return { data = {
                ExampleNet = { ssid = "ExampleNet", password = "pw" },
                Guest = { ssid = "Guest", password = "" },
                Known = { ssid = "Known", password = "x" },
            } }
        end
        package.loaded["ui/network/manager"].getConfiguredNetworks = function() return { { ssid = "Known" } } end
        assert.are.equal(2, Join.addSaved())
        assert.is_false(scanned)
    end)
end)
