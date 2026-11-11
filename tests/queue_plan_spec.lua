package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Plan = require("enhancer_queue_plan")

local function entry(id, bytes) return { id = id, title = "B" .. id, fileId = id * 10, format = "epub", bytes = bytes } end

describe("queue plan", function()
    it("adds a book once and removes it", function()
        local q = {}
        assert.is_true(Plan.add(q, entry(1, 5), 100))
        assert.is_false(Plan.add(q, entry(1, 5), 200))
        assert.are.equal(1, #q)
        assert.are.equal(100, q[1].added)
        assert.is_true(Plan.has(q, 1))
        assert.is_true(Plan.remove(q, 1))
        assert.is_false(Plan.remove(q, 1))
        assert.are.equal(0, #q)
    end)

    it("takes the oldest due books within the count cap", function()
        local q = {}
        for id = 1, 5 do Plan.add(q, entry(id, 10), id) end
        local due = Plan.due(q, 1000, { books = 3, bytes = 1000 })
        assert.are.same({ 1, 2, 3 }, { due[1].id, due[2].id, due[3].id })
    end)

    it("stops at the byte cap but always takes the first book", function()
        local q = {}
        Plan.add(q, entry(1, 500), 1)
        Plan.add(q, entry(2, 100), 2)
        local due = Plan.due(q, 10, { books = 3, bytes = 200 })
        assert.are.equal(1, #due)
        assert.are.equal(1, due[1].id)
    end)

    it("skips books waiting for a retry", function()
        local q = {}
        Plan.add(q, entry(1, 10), 1)
        Plan.add(q, entry(2, 10), 2)
        q[1].retry_at = 5000
        local due = Plan.due(q, 100)
        assert.are.equal(1, #due)
        assert.are.equal(2, due[1].id)
    end)

    it("backs off after failures and drops after the last try or when the book is gone", function()
        local e = entry(1, 10)
        local q = {}
        Plan.add(q, e, 0)
        e = q[1]
        assert.are.equal(e, Plan.failed(e, 1000))
        assert.are.equal(1000 + 3600, e.retry_at)
        Plan.failed(e, 1000)
        assert.are.equal(1000 + 4 * 3600, e.retry_at)
        Plan.failed(e, 1000)
        Plan.failed(e, 1000)
        assert.is_nil(Plan.failed(e, 1000))  -- the 5th failure drops it
        assert.is_nil(Plan.failed(entry(2, 1), 0, true))
    end)

    it("sums the queue", function()
        local q = {}
        Plan.add(q, entry(1, 10), 1)
        Plan.add(q, entry(2, 30), 2)
        assert.are.same({ count = 2, bytes = 40 }, Plan.summary(q))
    end)
end)
