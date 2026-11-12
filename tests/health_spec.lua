package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Health

describe("health", function()
    before_each(function()
        package.loaded["enhancer_health"] = nil
        Health = require("enhancer_health")
    end)

    it("says nothing is reported before any part is set", function()
        assert.are.equal("no parts reported yet", Health.summary())
    end)

    it("counts active parts and names the ones that are off", function()
        Health.set("light sheet", true)
        Health.set("reader panel", false, "readerconfig.lua not found")
        Health.set("wifi join", true)
        local active, total, off = Health.counts()
        assert.are.equal(2, active)
        assert.are.equal(3, total)
        assert.are.same({ "reader panel" }, off)
        assert.are.equal("2 of 3 parts active", Health.summary())
    end)

    it("a part set again keeps its place and takes the new state", function()
        Health.set("a", false, "x")
        Health.set("b", true)
        Health.set("a", true)
        assert.are.same({ "a", "b" }, { Health.list()[1].name, Health.list()[2].name })
        assert.is_true(Health.list()[1].ok)
    end)

    it("writes a full report with a line per part", function()
        Health.set("a", true)
        Health.set("b", false, "gone")
        assert.are.equal("On   a\nOFF  b (gone)", Health.fullReport())
    end)

    it("the short report names only what is off", function()
        Health.set("a", true)
        assert.are.equal("All 1 parts are active.", Health.report())
        Health.set("b", false, "gone")
        assert.are.equal("OFF  b (gone)\nThe other 1 are active.", Health.report())
    end)

    it("puts the version line first in the reports when there is one", function()
        Health.set("a", true)
        Health.header = "Enhancer 1 · KOReader x"
        assert.are.equal("Enhancer 1 · KOReader x\n\nAll 1 parts are active.", Health.report())
        assert.is_truthy(Health.fullReport():find("^Enhancer 1"))
    end)
end)
