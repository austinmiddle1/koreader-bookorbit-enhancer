--[[--
KOReader's top menu bar with BookOrbit's button first instead of last.

BookOrbit puts its tab into KOReader's cached menu-order tables (before the main menu) when it starts
and again when its "KOReader menu bar" setting changes (bookorbit_menu_pin.lua: ensure / refresh).
We run after both and move the tab to the front of the file manager's and the reader's button lists,
and the preview strip on BookOrbit's Opening page follows the real order.
--]]
local logger = require("logger")

local Menubar = { installed = false }

local TAB_ID = "bookorbit_tab"
local BUTTONS = "KOMenu:menu_buttons"
local ORDERS = { "ui/elements/filemanager_menu_order", "ui/elements/reader_menu_order" }

-- Moves the tab to the front of a button list. Returns whether anything changed.
function Menubar.moveFirst(buttons)
    if type(buttons) ~= "table" then return false end
    for index, id in ipairs(buttons) do
        if id == TAB_ID then
            if index == 1 then return false end
            table.remove(buttons, index)
            table.insert(buttons, 1, TAB_ID)
            return true
        end
    end
    return false
end

local function applyAll()
    for _i, name in ipairs(ORDERS) do
        local ok, order = pcall(require, name)
        if ok and type(order) == "table" and Menubar.moveFirst(order[BUTTONS]) then
            logger.info("[enhancer] menubar: BookOrbit button moved first in", name)
        end
    end
end

-- Icon names of KOReader's bar, in the order the real bar has them.
local STRIP_ICONS = {
    filemanager_settings = "appbar.filebrowser", filemanager = "appbar.filebrowser", setting = "appbar.settings",
    tools = "appbar.tools", search = "appbar.search", main = "appbar.menu", [TAB_ID] = "bookorbit",
}

local function stripNames()
    local ok, order = pcall(require, ORDERS[1])
    local names = {}
    if ok and type(order) == "table" and type(order[BUTTONS]) == "table" then
        for _i, id in ipairs(order[BUTTONS]) do
            if STRIP_ICONS[id] then names[#names + 1] = STRIP_ICONS[id] end
        end
    end
    if #names == 0 then return nil end
    return names
end

-- BookOrbit's preview of the bar (a local function of its settings page), drawn from the real order.
local function replaceStrip(SettingsPage, findSlot)
    local holder, index, original = findSlot(SettingsPage.open, "menuBarStrip")
    if not holder then return false end
    debug.setupvalue(holder, index, function(page, w)
        local names = stripNames()
        local fine, strip = pcall(function()
            if not names then error("no order", 0) end
            local IconWidget = require("ui/widget/iconwidget")
            local BoardUI = require("bookorbit_board_ui")
            local BoardMetrics = require("bookorbit_board_metrics")
            local MenuUI = require("bookorbit_menu_ui")
            local INK, px = BoardMetrics.INK, BoardMetrics.px
            local cell_s = math.min(px(44), math.floor(w / #names))
            local s = math.min(px(30), cell_s - px(8))
            local children = { BoardUI.flex(0) }
            for _i, name in ipairs(names) do
                local glyph
                if name == "bookorbit" then
                    glyph = MenuUI.tabIcon(s, page.plugin:menuBarIconPath())
                else
                    glyph = IconWidget:new{ icon = name, width = s, height = s }
                end
                local cell = BoardUI.hstack({ w = cell_s, h = cell_s }, { BoardUI.flex(0), glyph, BoardUI.flex(0) })
                if name == "bookorbit" then
                    cell = BoardUI.overlay(cell_s, cell_s, {
                        { widget = cell },
                        { widget = BoardUI.box({ w = cell_s, h = cell_s, radius = px(10), border = math.max(1, px(1.5)), border_col = INK.black }) },
                    })
                end
                children[#children + 1] = cell
                children[#children + 1] = BoardUI.flex(0)
            end
            local row = BoardUI.hstack({ w = w, h = px(52) }, children)
            return BoardUI.vstack({ w = w }, { row, BoardUI.rect(w, math.max(1, px(1.5)), INK.black) })
        end)
        if fine then return strip end
        logger.warn("[enhancer] menubar: preview not redrawn, using BookOrbit's:", strip)
        return original(page, w)
    end)
    return true
end

--- Call once BookOrbit's code can be loaded. findSlot(fn, name) finds an upvalue of a BookOrbit function
--- (enhancer_bo_settings.lua owns it).
function Menubar.install(findSlot)
    if Menubar.installed then return true end
    local ok, Pin = pcall(require, "bookorbit_menu_pin")
    if not ok or type(Pin) ~= "table" or type(Pin.ensure) ~= "function" then
        logger.warn("[enhancer] menubar: BookOrbit's menu pin not found, button stays where it is")
        return false
    end
    for _i, name in ipairs({ "ensure", "refresh" }) do
        local orig = Pin[name]
        if type(orig) == "function" then
            Pin[name] = function(...)
                local results = { orig(...) }
                pcall(applyAll)
                return unpack(results, 1, table.maxn(results))
            end
        end
    end
    pcall(applyAll)  -- BookOrbit may have run already
    Menubar.installed = true
    if findSlot then
        local fine, SettingsPage = pcall(require, "bookorbit_settings_page")
        if fine and type(SettingsPage) == "table" then pcall(replaceStrip, SettingsPage, findSlot) end
    end
    return true
end

return Menubar
