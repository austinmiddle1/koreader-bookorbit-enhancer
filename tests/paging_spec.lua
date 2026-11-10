package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Paging = require("enhancer_paging")

local function list(n)
    local t = {}
    for i = 1, n do t[i] = { id = i } end
    return t
end

describe("paging", function()
    it("returns the asked page", function()
        local b = Paging.slice(list(30), { page = 2, size = 12 })
        assert.are.equal(12, #b.items)
        assert.are.equal(13, b.items[1].id)
        assert.are.equal(30, b.total)
        assert.are.equal(2, b.page)
        assert.is_true(b.hasNext)
        assert.is_true(b.hasPrevious)
    end)

    it("returns a short last page", function()
        local b = Paging.slice(list(30), { page = 3, size = 12 })
        assert.are.equal(6, #b.items)
        assert.is_false(b.hasNext)
    end)

    it("clamps a page past the end to the last page", function()
        local b = Paging.slice(list(30), { page = 9, size = 12 })
        assert.are.equal(3, b.page)
        assert.are.equal(25, b.items[1].id)
    end)

    it("pages by offset when given one", function()
        local b = Paging.slice(list(30), { offset = 20, size = 12 })
        assert.are.equal(21, b.items[1].id)
        assert.are.equal(10, #b.items)
        assert.are.equal(20, b.offset)
        assert.are.equal(2, b.page)
    end)

    it("handles one book and no size", function()
        local b = Paging.slice(list(1), {})
        assert.are.equal(1, #b.items)
        assert.are.equal(1, b.page)
        assert.is_false(b.hasNext)
    end)

    it("parses id lists", function()
        assert.are.same({ 12, 5, 40 }, Paging.ids("12,5,40"))
        assert.are.same({}, Paging.ids(nil))
    end)
end)
