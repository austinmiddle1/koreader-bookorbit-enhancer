package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Policy = require("enhancer_sync_policy")

local MIN = 60
local function base(over)
    local s = {
        now = 100000, enabled = true, logged_in = true, connected = false,
        in_flight = false, asleep = false, battery = 80, charging = false,
        last_attempt = nil, failures = 0, interval = 30 * MIN, quiet_radio = true,
    }
    for k, v in pairs(over or {}) do s[k] = v end
    return s
end

describe("sync policy", function()
    it("connects on the first run when offline", function()
        assert.are.equal("connect_and_sync", Policy.decide(base()).action)
    end)

    it("just syncs when already connected", function()
        assert.are.equal("sync", Policy.decide(base{ connected = true }).action)
    end)

    it("waits when disabled, logged out, asleep or in flight", function()
        for _, over in ipairs{ { enabled = false }, { logged_in = false }, { asleep = true }, { in_flight = true } } do
            assert.are.equal("wait", Policy.decide(base(over)).action)
        end
    end)

    it("waits out the interval after a success", function()
        local d = Policy.decide(base{ last_attempt = 100000 - 10 * MIN })
        assert.are.equal("wait", d.action)
        assert.are.equal(20 * MIN, d.delay)
        assert.are.equal("connect_and_sync", Policy.decide(base{ last_attempt = 100000 - 30 * MIN }).action)
    end)

    it("backs off 5, 10, 20 min then the interval after failures", function()
        assert.are.equal(5 * MIN, Policy.delayAfter(1, 30 * MIN))
        assert.are.equal(10 * MIN, Policy.delayAfter(2, 30 * MIN))
        assert.are.equal(20 * MIN, Policy.delayAfter(3, 30 * MIN))
        assert.are.equal(30 * MIN, Policy.delayAfter(4, 30 * MIN))
        assert.are.equal(30 * MIN, Policy.delayAfter(0, 30 * MIN))
    end)

    it("never backs off longer than the interval", function()
        assert.are.equal(15 * MIN, Policy.delayAfter(3, 15 * MIN))
    end)

    it("retries sooner after a failure", function()
        local d = Policy.decide(base{ last_attempt = 100000 - 4 * MIN, failures = 1 })
        assert.are.equal("wait", d.action)
        assert.are.equal(1 * MIN, d.delay)
        assert.are.equal("connect_and_sync", Policy.decide(base{ last_attempt = 100000 - 5 * MIN, failures = 1 }).action)
    end)

    it("does not turn Wi-Fi on with a low battery unless charging", function()
        assert.are.equal("low_battery", Policy.decide(base{ battery = 10 }).reason)
        assert.are.equal("connect_and_sync", Policy.decide(base{ battery = 10, charging = true }).action)
        -- Already connected costs nothing extra.
        assert.are.equal("sync", Policy.decide(base{ battery = 10, connected = true }).action)
    end)

    it("keeps out of the way while Wi-Fi is on but not connected (someone connecting by hand)", function()
        local d = Policy.decide(base{ radio_on = true })
        assert.are.equal("wait", d.action)
        assert.are.equal("wifi_busy", d.reason)
        assert.are.equal("sync", Policy.decide(base{ radio_on = true, connected = true }).action)
    end)

    it("waits a few minutes after anyone used Wi-Fi, unless a person asked for the sync", function()
        local d = Policy.decide(base{ last_network_event = 100000 - 60 })
        assert.are.equal("wait", d.action)
        assert.are.equal("recent_wifi_activity", d.reason)
        assert.are.equal(Policy.QUIET - 60 + 1, d.delay)
        assert.are.equal("connect_and_sync", Policy.decide(base{ last_network_event = 100000 - Policy.QUIET }).action)
        assert.are.equal("connect_and_sync", Policy.decide(base{ last_network_event = 100000 - 60, manual = true }).action)
        -- a manual sync still doesn't fight a connection in progress
        assert.are.equal("wait", Policy.decide(base{ radio_on = true, manual = true }).action)
    end)

    it("does not connect without a quiet radio path", function()
        local d = Policy.decide(base{ quiet_radio = false })
        assert.are.equal("wait", d.action)
        assert.are.equal("no_quiet_radio", d.reason)
    end)

    it("does not try to connect when no Wi-Fi network has ever been saved", function()
        local d = Policy.decide(base{ saved_networks = 0 })
        assert.are.equal("wait", d.action)
        assert.are.equal("no_saved_network", d.reason)
        assert.are.equal("connect_and_sync", Policy.decide(base{ saved_networks = 2 }).action)
        assert.are.equal("connect_and_sync", Policy.decide(base{ saved_networks = nil }).action)
        -- already connected (by hand): sync as usual
        assert.are.equal("sync", Policy.decide(base{ saved_networks = 0, connected = true }).action)
    end)
end)
