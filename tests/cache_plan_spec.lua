package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Plan = require("enhancer_cache_plan")

local function book(id, updated, cover)
    return { id = id, updatedAt = updated, hasCover = cover ~= false }
end

describe("cover key", function()
    it("matches BookOrbit's <id>_<digits of updatedAt>", function()
        assert.are.equal("72_20261030074341253", Plan.coverKey(book(72, "2026-10-30T07:43:41.253Z")))
    end)

    it("uses 0 without updatedAt and cuts very long tokens to 16 + 16", function()
        assert.are.equal("5_0", Plan.coverKey({ id = 5 }))
        local long = string.rep("1", 20) .. string.rep("2", 20)
        assert.are.equal("5_" .. string.rep("1", 16) .. string.rep("2", 16), Plan.coverKey({ id = 5, updatedAt = long }))
    end)

    it("refuses ids it can't key", function()
        assert.is_nil(Plan.coverKey({ id = 0 }))
        assert.is_nil(Plan.coverKey({ id = 1.5 }))
        assert.is_nil(Plan.coverKey({ id = "7" }))
        assert.is_nil(Plan.coverKey({ id = 2147483648 }))
        assert.is_nil(Plan.coverKey(nil))
    end)
end)

describe("picking covers", function()
    local have = { ["1_0"] = true }
    local function exists(k) return have[k] == true end

    it("skips covers on disk, books without covers and duplicates, in order", function()
        local out = Plan.pickMissing({ book(1), book(2), book(2), book(3, nil, false), book(4) }, exists, nil, 10)
        assert.are.same({ { id = 2, key = "2_0" }, { id = 4, key = "4_0" } }, out)
    end)

    it("stops at the quota", function()
        local out = Plan.pickMissing({ book(2), book(3), book(4) }, exists, nil, 2)
        assert.are.equal(2, #out)
        assert.are.equal(3, out[2].id)
    end)

    it("skips covers that failed before", function()
        local out = Plan.pickMissing({ book(2), book(3) }, exists, { ["2_0"] = true }, 5)
        assert.are.same({ { id = 3, key = "3_0" } }, out)
    end)

    it("treats a changed cover (new updatedAt) as missing", function()
        local out = Plan.pickMissing({ book(1, "2026-11-01T00:00:00Z") }, exists, nil, 5)
        assert.are.equal(1, #out)
    end)
end)

describe("old cover versions", function()
    it("keeps only the newest file for each book id", function()
        local names = { "28_20261030020556999.jpg", "28_20261030073153595.jpg", "25_20261029025352508.jpg",
            "25_20261030073049299.jpg", "7_20261001000000000.jpg" }
        local out = Plan.staleCovers(names)
        table.sort(out)
        assert.are.same({ "25_20261029025352508.jpg", "28_20261030020556999.jpg" }, out)
    end)

    it("treats author portraits as their own series and ignores other files", function()
        local out = Plan.staleCovers({ "12_100.jpg", "a12_100.jpg", "a12_200.jpg", "notes.jpg", "12_100.jpg.part" })
        assert.are.same({ "a12_100.jpg" }, out)
    end)

    it("compares tokens of different lengths by length first", function()
        assert.are.same({ "5_99.jpg" }, Plan.staleCovers({ "5_99.jpg", "5_100.jpg" }))
    end)

    it("removes nothing when every book has one file", function()
        assert.are.same({}, Plan.staleCovers({ "1_1.jpg", "2_2.jpg" }))
    end)
end)

describe("room and trimming", function()
    it("never reports negative room", function()
        assert.are.equal(10, Plan.room(450, 440))
        assert.are.equal(0, Plan.room(450, 500))
    end)

    it("removes the oldest files down to the limit", function()
        local files = { { path = "c", mtime = 30 }, { path = "a", mtime = 10 }, { path = "b", mtime = 20 }, { path = "d", mtime = 40 } }
        assert.are.same({ "a", "b" }, Plan.excess(files, 2))
        assert.are.same({}, Plan.excess(files, 4))
        assert.are.equal("c", files[1].path)  -- input order untouched
    end)
end)

describe("scan frequency", function()
    it("does a full scan at first, then only page 1 for a day after a clean scan", function()
        assert.is_true(Plan.FULL_SCAN_PAGES >= 100)  -- a library of 10,000 books fits
        assert.are.equal(Plan.FULL_SCAN_PAGES, Plan.scanPages({}, 1000))
        assert.are.equal(1, Plan.scanPages({ clean_at = 1000 }, 1000 + 3600))
        assert.are.equal(Plan.FULL_SCAN_PAGES, Plan.scanPages({ clean_at = 1000 }, 1000 + Plan.RESCAN_AFTER + 1))
    end)

    it("marks clean only after a full scan with nothing missing, and clears it when something is", function()
        assert.are.equal(500, Plan.nextCleanAt(nil, true, 0, 500))
        assert.is_nil(Plan.nextCleanAt(100, true, 3, 500))
        assert.is_nil(Plan.nextCleanAt(100, false, 1, 500))
        assert.are.equal(100, Plan.nextCleanAt(100, false, 0, 500))
        assert.is_nil(Plan.nextCleanAt(nil, false, 0, 500))
    end)
end)

describe("battery", function()
    it("skips covers when low and not charging", function()
        assert.is_false(Plan.allowPrefetch(20, false))
        assert.is_true(Plan.allowPrefetch(20, true))
        assert.is_true(Plan.allowPrefetch(30, false))
        assert.is_true(Plan.allowPrefetch(nil, false))
    end)
end)
