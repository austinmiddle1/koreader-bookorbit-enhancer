package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Compat = require("enhancer_compat")

describe("compat", function()
    it("is silent when both versions are the ones built for", function()
        assert.are.same({}, Compat.check(Compat.BUILT_FOR.koreader, Compat.BUILT_FOR.bookorbit))
        assert.is_nil(Compat.notice(Compat.BUILT_FOR.koreader, Compat.BUILT_FOR.bookorbit))
    end)

    it("names a different KOReader", function()
        local lines = Compat.check("v2026.04", Compat.BUILT_FOR.bookorbit)
        assert.are.equal(1, #lines)
        assert.truthy(lines[1]:find("v2026.04", 1, true))
    end)

    it("treats a nightly after the release as a different build", function()
        assert.is_false(Compat.sameKoreader("v2026.03-12-gabcdef"))
    end)

    it("names a different BookOrbit plugin", function()
        local lines = Compat.check(Compat.BUILT_FOR.koreader, "2.2.0")
        assert.are.equal(1, #lines)
        assert.truthy(lines[1]:find("2.2.0", 1, true))
    end)

    it("reports versions that can't be read", function()
        assert.are.equal(2, #Compat.check(nil, nil))
        assert.truthy(Compat.notice(nil, nil):find("unknown", 1, true))
    end)

    it("keys a pair of versions so a notice shows once per pair", function()
        assert.are_not.equal(Compat.key("a", "1"), Compat.key("a", "2"))
        assert.are.equal(Compat.key("a", "1"), Compat.key("a", "1"))
    end)
end)
