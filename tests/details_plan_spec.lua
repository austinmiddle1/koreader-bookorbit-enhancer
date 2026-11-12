package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Plan = require("enhancer_details_plan")

describe("details plan", function()
    it("keeps the page's fields and each file's identity, and drops what expires", function()
        local detail = {
            id = 7, title = "T", description = "D", publisher = "P", pageCount = 100, genres = { "g" },
            relatedSections = { { id = "similar" } }, downloadUrl = "/x",
            files = { { id = 3, format = "epub", role = "primary", sizeBytes = 10, selection = "tok",
                downloadUrl = "/d", delivery = { a = 1 }, devicePath = "A/B.epub" } },
        }
        local out = Plan.strip(detail)
        assert.are.equal("D", out.description)
        assert.are.equal(100, out.pageCount)
        assert.is_nil(out.relatedSections)
        assert.is_nil(out.downloadUrl)
        assert.are.equal(1, #out.files)
        assert.are.equal("A/B.epub", out.files[1].devicePath)
        assert.is_nil(out.files[1].selection)
        assert.is_nil(out.files[1].downloadUrl)
        assert.is_nil(out.files[1].delivery)
        assert.is_not_nil(detail.relatedSections)  -- the input is untouched
    end)

    it("copes with a detail without files", function()
        assert.are.same({}, Plan.strip({ id = 1 }).files)
    end)

    it("picks new and changed books, in order, up to the limit", function()
        local books = { { id = 1, updatedAt = "a" }, { id = 2, updatedAt = "b" }, { id = 3, updatedAt = "c" }, { id = 4, updatedAt = "d" } }
        local have = { [1] = "a", [2] = "old", [4] = "d" }
        assert.are.same({ 2, 3 }, Plan.pending(books, have))
        assert.are.same({ 2 }, Plan.pending(books, have, 1))
    end)

    it("fetches nothing when everything is current", function()
        assert.are.same({}, Plan.pending({ { id = 1, updatedAt = "a" } }, { [1] = "a" }))
    end)

    it("keeps the similar shelf as ids, without the book itself, at most 12", function()
        local books = {}
        for i = 1, 20 do books[#books + 1] = { id = 100 + i, title = "x" } end
        books[#books + 1] = { id = 7 }
        local ids = Plan.similarIds({ id = 7, relatedSections = {
            { id = "author", books = { { id = 5 } } }, { id = "similar", books = books } } })
        assert.are.equal(12, #ids)
        assert.are.equal(101, ids[1])
        local out = Plan.strip({ id = 7, relatedSections = { { id = "similar", books = { { id = 9 } } } } })
        assert.are.same({ 9 }, out.similarIds)
        assert.is_nil(out.relatedSections)
    end)

    it("stores an empty list when there is no similar shelf, so the page counts as current", function()
        assert.are.same({}, Plan.strip({ id = 1 }).similarIds)
    end)

    it("puts the similar books in the stored order and leaves out those the library copy lacks", function()
        local items = { { id = 3, title = "c" }, { id = 1, title = "a" } }
        local out = Plan.similarBooks({ 1, 2, 3 }, items)
        assert.are.same({ 1, 3 }, { out[1].id, out[2].id })
        assert.are.equal(2, #out)
    end)
end)
