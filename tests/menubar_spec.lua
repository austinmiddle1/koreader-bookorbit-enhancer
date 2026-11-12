package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
package.loaded["logger"] = { info = function() end, warn = function() end }
local Menubar = require("enhancer_menubar")

describe("menu bar order", function()
    it("moves BookOrbit's button to the front", function()
        local buttons = { "filemanager_settings", "setting", "tools", "search", "bookorbit_tab", "main" }
        assert.is_true(Menubar.moveFirst(buttons))
        assert.are.same({ "bookorbit_tab", "filemanager_settings", "setting", "tools", "search", "main" }, buttons)
    end)

    it("leaves a list alone when the button is already first or missing", function()
        local first = { "bookorbit_tab", "main" }
        assert.is_false(Menubar.moveFirst(first))
        assert.are.same({ "bookorbit_tab", "main" }, first)
        local none = { "setting", "main" }
        assert.is_false(Menubar.moveFirst(none))
        assert.are.same({ "setting", "main" }, none)
        assert.is_false(Menubar.moveFirst(nil))
    end)

    describe("opening tab", function()
        it("skips BookOrbit's own tab on a menu that would open on it", function()
            assert.are.equal(2, Menubar.openingTab(nil, nil, true))   -- a new device
            assert.are.equal(2, Menubar.openingTab(nil, 1, true))
        end)

        it("keeps the remembered tab, and any tab asked for by number", function()
            assert.is_nil(Menubar.openingTab(nil, 3, true))
            assert.are.equal(1, Menubar.openingTab(1, nil, true))
            assert.are.equal(4, Menubar.openingTab(4, 1, true))
        end)

        it("leaves everything as it was when BookOrbit's tab isn't first", function()
            assert.is_nil(Menubar.openingTab(nil, 1, false))
            assert.is_nil(Menubar.openingTab(nil, nil, false))
        end)
    end)

    describe("tab for a tap", function()
        it("sends the middle and the right of the top away from BookOrbit's tab", function()
            assert.are.equal(2, Menubar.locationTab(1, 500, 800, true))   -- the middle, remembered tab is 1
            assert.are.equal(2, Menubar.locationTab(1, nil, 800, true))
        end)

        it("keeps a tap on the far left on BookOrbit's tab", function()
            assert.are.equal(1, Menubar.locationTab(1, 100, 800, true))
        end)

        it("passes every other tab, and everything when BookOrbit isn't first", function()
            assert.are.equal(5, Menubar.locationTab(5, 700, 800, true))
            assert.are.equal(1, Menubar.locationTab(1, 500, 800, false))
        end)
    end)
end)
