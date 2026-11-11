package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Config = require("enhancer_config")

describe("config", function()
    it("falls back to defaults", function()
        assert.is_true(Config.get({}, "prefetch_covers"))
        assert.are.equal(100, Config.get({}, "prefetch_per_sync"))
        assert.are.equal(2000, Config.get(nil, "cover_limit"))
    end)

    it("takes any whole number in range, not only presets", function()
        assert.are.equal(137, Config.get({ prefetch_per_sync = 137 }, "prefetch_per_sync"))
        assert.are.equal(1234, Config.get({ cover_limit = 1234 }, "cover_limit"))
        assert.is_false(Config.get({ prefetch_covers = false }, "prefetch_covers"))
    end)

    it("ignores stored values that are out of range or not whole numbers", function()
        assert.are.equal(100, Config.get({ prefetch_per_sync = 3 }, "prefetch_per_sync"))
        assert.are.equal(2000, Config.get({ cover_limit = 10 }, "cover_limit"))
        assert.are.equal(2000, Config.get({ cover_limit = 500000 }, "cover_limit"))
        assert.are.equal(2000, Config.get({ cover_limit = 1500.5 }, "cover_limit"))
        assert.are.equal(2000, Config.get({ cover_limit = "lots" }, "cover_limit"))
        assert.is_true(Config.get({ prefetch_covers = "yes" }, "prefetch_covers"))
    end)

    it("treats 0 as no limit", function()
        assert.are.equal(0, Config.get({ cover_limit = 0 }, "cover_limit"))
        assert.are.equal(math.huge, Config.effective({ cover_limit = 0 }, "cover_limit"))
        assert.are.equal(math.huge, Config.effective({ prefetch_per_sync = 0 }, "prefetch_per_sync"))
        assert.are.equal(2000, Config.effective({}, "cover_limit"))
    end)

    it("sets only allowed values", function()
        local s = {}
        assert.is_true(Config.set(s, "cover_limit", 777))
        assert.are.equal(777, s.cover_limit)
        assert.is_true(Config.set(s, "cover_limit", 0))
        local ok, why = Config.set(s, "cover_limit", 50)
        assert.is_false(ok)
        assert.are.equal("invalid", why)
        assert.are.equal(0, s.cover_limit)
        assert.is_false((Config.set(s, "nope", 1)))
        assert.is_true(Config.set(s, "prefetch_covers", false))
        assert.is_false(s.prefetch_covers)
    end)

    it("keeps every preset inside its range, and says which values are presets", function()
        for key, presets in pairs(Config.PRESETS) do
            for _i, p in ipairs(presets) do
                assert.is_true(Config.set({}, key, p), key .. " " .. p)
            end
        end
        assert.is_true(Config.isPreset("cover_limit", 2000))
        assert.is_false(Config.isPreset("cover_limit", 1234))
    end)

    it("shares one settings table", function()
        local store = {}
        local rs = {
            readSetting = function(_, k) return store[k] end,
            saveSetting = function(_, k, v) store[k] = v end,
        }
        local a = Config.store(rs)
        a.x = 1
        assert.are.equal(1, Config.store(rs).x)
    end)

    it("has the queue and feature settings", function()
        assert.are.equal(3, Config.get({}, "queue_books"))
        assert.are.equal(150, Config.get({}, "queue_mb"))
        assert.are.equal(30, Config.get({}, "queue_min_battery"))
        assert.is_false(Config.get({}, "queue_charging_only"))
        assert.is_true(Config.get({}, "feat_book_pages"))
        assert.are.equal(math.huge, Config.effective({ queue_books = 0 }, "queue_books"))
        assert.are.equal(3, Config.get({ queue_books = 500 }, "queue_books"))
    end)
end)
