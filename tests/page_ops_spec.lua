package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Ops = require("enhancer_page_ops")

local function pages(...)
    local t = {}
    for i, id in ipairs({ ... }) do t[i] = { id = id, items = {} } end
    return t
end
local function ids(list)
    local out = {}
    for i, p in ipairs(list) do out[i] = p.id end
    return table.concat(out, ",")
end

describe("page ops", function()
    it("adds after a page and returns its index", function()
        local p = pages("a", "b", "c")
        assert.are.equal(3, Ops.add(p, { id = "x" }, 2))
        assert.are.equal("a,b,x,c", ids(p))
    end)

    it("adds at the end by default and at the start after 0", function()
        local p = pages("a", "b")
        assert.are.equal(3, Ops.add(p, { id = "x" }))
        assert.are.equal(1, Ops.add(p, { id = "y" }, 0))
        assert.are.equal("y,a,b,x", ids(p))
    end)

    it("stops at the maximum", function()
        local p = {}
        for i = 1, Ops.MAX do p[i] = { id = "p" .. i } end
        local at, why = Ops.add(p, { id = "x" })
        assert.is_nil(at)
        assert.are.equal("max", why)
        assert.are.equal(Ops.MAX, #p)
    end)

    it("deletes and says which page to show", function()
        local p = pages("a", "b", "c")
        assert.are.equal(2, Ops.delete(p, 2))
        assert.are.equal("a,c", ids(p))
        assert.are.equal(1, Ops.delete(p, 2))  -- last one gone: show the new last
        assert.are.equal("a", ids(p))
    end)

    it("never deletes the last page", function()
        local p = pages("a")
        local at, why = Ops.delete(p, 1)
        assert.is_nil(at)
        assert.are.equal("min", why)
        assert.are.equal("a", ids(p))
    end)

    it("moves a page and reports its new index", function()
        local p = pages("a", "b", "c")
        assert.are.equal(1, Ops.move(p, 2, -1))
        assert.are.equal("b,a,c", ids(p))
        assert.are.equal(3, Ops.move(p, 2, 1))
        assert.are.equal("b,c,a", ids(p))
    end)

    it("doesn't move past either end", function()
        local p = pages("a", "b")
        assert.is_nil(Ops.move(p, 1, -1))
        assert.is_nil(Ops.move(p, 2, 1))
        assert.are.equal("a,b", ids(p))
    end)

    it("makes ids that no page or name uses, and counts up", function()
        local id, n = Ops.newId(pages("p1", "p2"), { p3 = "Old" }, 0)
        assert.are.equal("p4", id)
        assert.are.equal(4, n)
        assert.are.equal("p5", (Ops.newId(pages("p1"), {}, n)))
    end)

    it("renames, trims, caps and clears", function()
        local names = {}
        assert.are.equal("Reading", Ops.rename(names, "p1", "  Reading  "))
        assert.are.equal("Reading", names.p1)
        assert.are.equal(Ops.NAME_MAX, #Ops.rename(names, "p2", string.rep("x", 40)))
        -- multi-byte characters are cut whole
        local accented = Ops.rename(names, "p3", string.rep("\195\169", 20))
        assert.are.equal(Ops.NAME_MAX * 2, #accented)
        assert.are.equal(string.rep("\195\169", Ops.NAME_MAX), accented)
        assert.is_nil(Ops.rename(names, "p1", "   "))
        assert.is_nil(names.p1)
    end)

    it("prunes names of deleted pages", function()
        local out = Ops.prune({ a = "A", gone = "G" }, pages("a", "b"))
        assert.are.same({ a = "A" }, out)
    end)
end)
