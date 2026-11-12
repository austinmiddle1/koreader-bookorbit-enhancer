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

    it("names the plugin version and both others in the header", function()
        assert.are.equal("Enhancer " .. Compat.VERSION .. " · KOReader v1 · BookOrbit plugin 2", Compat.header("v1", "2"))
    end)

    it("is built for the same versions the CI job checks, and the README names", function()
        local function read(path) local f = assert(io.open(path)); local t = f:read("*a"); f:close(); return t end
        local ci = read(".github/workflows/ci.yml")
        assert.is_truthy(ci:find('koreader: "' .. Compat.BUILT_FOR.koreader .. '"', 1, true))
        assert.is_truthy(read("README.md"):find(Compat.BUILT_FOR.koreader, 1, true))
    end)
end)
