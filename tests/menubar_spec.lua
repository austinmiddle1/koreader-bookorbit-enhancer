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
end)
