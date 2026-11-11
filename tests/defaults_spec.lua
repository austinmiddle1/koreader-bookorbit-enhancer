package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Defaults = require("enhancer_defaults")

local function fake()
    local store, flushes = {}, 0
    return {
        readSetting = function(_, k) return store[k] end,
        saveSetting = function(_, k, v) store[k] = v end,
        flush = function() flushes = flushes + 1 end,
        store = store,
        flushes = function() return flushes end,
    }
end

describe("defaults", function()
    it("sets all the defaults on first run", function()
        local rs, bo = fake(), { auto_sync = false, skip_sync_when_offline = false, catalog_auto_open = "off" }
        local changes = Defaults.apply(rs, bo)
        assert.are.equal(5, #changes)
        assert.are.equal("home", bo.catalog_auto_open)
        assert.are.equal("reader", bo.catalog_board.preset)
        assert.are.equal("turn_on", rs.store.wifi_enable_action)
        assert.is_true(bo.auto_sync)
        assert.is_true(bo.skip_sync_when_offline)
        assert.are.equal(1, rs.flushes())
    end)

    it("applies only once, so later changes stick", function()
        local rs, bo = fake(), { auto_sync = false }
        Defaults.apply(rs, bo)
        bo.auto_sync = false
        rs.store.wifi_enable_action = "prompt"
        assert.is_nil(Defaults.apply(rs, bo))
        assert.is_false(bo.auto_sync)
        assert.are.equal("prompt", rs.store.wifi_enable_action)
    end)

    it("force re-applies", function()
        local rs, bo = fake(), {}
        Defaults.apply(rs, bo)
        bo.auto_sync = false
        local changes = Defaults.apply(rs, bo, true)
        assert.are.same({ "auto_sync" }, changes)
        assert.is_true(bo.auto_sync)
    end)

    it("reports only what changed", function()
        local rs, bo = fake(), { auto_sync = true, skip_sync_when_offline = true, catalog_auto_open = "home", catalog_board = {} }
        rs.store.wifi_enable_action = "turn_on"
        rs.store.bookorbit_enhancer = { defaults_version = Defaults.VERSION }
        assert.are.same({}, Defaults.apply(rs, bo, true))
    end)

    it("does nothing, and does not mark itself applied, without BookOrbit", function()
        local rs = fake()
        assert.is_nil(Defaults.apply(rs, nil))
        assert.is_nil(rs.store.bookorbit_enhancer)
        assert.is_nil(rs.store.wifi_enable_action)
    end)

    it("keeps the other enhancer settings", function()
        local rs, bo = fake(), {}
        rs.store.bookorbit_enhancer = { bg_sync = false }
        Defaults.apply(rs, bo)
        assert.is_false(rs.store.bookorbit_enhancer.bg_sync)
        assert.are.equal(Defaults.VERSION, rs.store.bookorbit_enhancer.defaults_version)
    end)

    it("a new default doesn't reset ones changed since", function()
        local rs, bo = fake(), { auto_sync = false, catalog_auto_open = "off", catalog_board = {} }
        rs.store.bookorbit_enhancer = { defaults_version = 1 }
        local changes = Defaults.apply(rs, bo)
        assert.are.same({ "catalog_auto_open", "home layout" }, changes)
        assert.are.equal("reader", bo.catalog_board.preset)
        assert.is_false(bo.auto_sync)
        assert.are.equal("home", bo.catalog_auto_open)
    end)

    it("gives the Enhancer's Home layout to a fresh install and once to an older one, then never replaces a saved one", function()
        local mine = { preset = "stats", custom = {} }
        local rs, bo = fake(), { catalog_board = mine }
        Defaults.apply(rs, bo)           -- older install: replaced once
        assert.are_not.equal(mine, bo.catalog_board)
        bo.catalog_board = mine           -- the reader saves their own afterwards
        Defaults.apply(rs, bo, true)
        assert.are.equal(mine, bo.catalog_board)
        local fresh_rs, fresh = fake(), {}
        Defaults.apply(fresh_rs, fresh)
        assert.are.equal(4, #fresh.catalog_board.custom["4"].pages)
        -- a copy, so editing the board never edits the shipped default
        fresh.catalog_board.custom["4"].pages[1].id = "changed"
        assert.are.equal("home", Defaults.board().custom["4"].pages[1].id)
    end)
end)
