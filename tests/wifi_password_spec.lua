package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
-- The module loads KOReader's logger/gettext; stub just enough for the pure parts.
package.preload["logger"] = function() return { info = function() end, warn = function() end } end
package.preload["gettext"] = function() return function(s) return s end end
package.preload["ffi/util"] = function()
    return { template = function(s, ...) local a = { ... }; return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end)) end }
end
local Password = require("enhancer_wifi_password")

describe("wifi password", function()
    it("recognises the supplicant's wrong-key reports", function()
        assert.is_true(Password.isWrongKey('CTRL-EVENT-SSID-TEMP-DISABLED id=0 ssid="ExampleNet" auth_failures=1 duration=10 reason=WRONG_KEY'))
        assert.is_true(Password.isWrongKey("WPA: 4-Way Handshake failed - pre-shared key may be incorrect"))
    end)

    it("does not take other messages for it", function()
        assert.is_false(Password.isWrongKey("CTRL-EVENT-DISCONNECTED bssid=aa:bb reason=3"))
        assert.is_false(Password.isWrongKey("CTRL-EVENT-SCAN-RESULTS"))
        assert.is_false(Password.isWrongKey(nil))
        assert.is_false(Password.isWrongKey(42))
    end)

    it("words the problem for a new entry and for a long-saved one", function()
        assert.are.equal("Wrong password for ExampleNet. It wasn't saved. Check it and try again.", Password.message("ExampleNet", true))
        assert.is_truthy(Password.message("ExampleNet", false):find("out of date", 1, true))
        assert.is_truthy(Password.message(nil, true):find("?", 1, true))
    end)
end)
