package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Features = require("enhancer_features")

describe("features", function()
    it("are all on by default", function()
        local on, total = Features.count({})
        assert.are.equal(total, on)
    end)

    it("turn off on their own switch", function()
        assert.is_false(Features.enabled({ feat_light = false }, "feat_light"))
        assert.is_true(Features.enabled({ feat_light = false }, "reader_panel"))
        assert.is_false(Features.enabled({ plain_tiles = false }, "plain_tiles"))
    end)

    it("book pages need the offline library", function()
        local s = { feat_offline_library = false }
        assert.is_false(Features.enabled(s, "feat_book_pages"))
        assert.is_true(Features.switch(s, "feat_book_pages"))  -- the toggle itself still reads on
        assert.is_true(Features.enabled({}, "feat_book_pages"))
        assert.is_false(Features.enabled({ feat_book_pages = false }, "feat_book_pages"))
    end)

    it("counts what is on", function()
        local on, total = Features.count({ feat_wifi = false, feat_offline_library = false })
        assert.are.equal(total - 3, on)  -- wifi, offline library, and book pages (which needs it)
    end)
end)
