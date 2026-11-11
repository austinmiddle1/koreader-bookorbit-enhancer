--[[--
Puts the reading panel (enhancer_reader_panel.lua) where KOReader opens its top menu and bottom settings
panel. Spec: docs/spec/reader-panel.md.

ReaderMenu and ReaderConfig are wrapped at class level: their touch zones call the method when the gesture
fires, and ReaderUI builds new instances for every book. A tap or swipe on the stock zones first sends
ShowConfigMenu and then calls onShowMenu; the first is silenced so one panel opens. Anything that goes
wrong, or a book the panel doesn't cover (PDFs), runs the stock code.
--]]
local DataStorage = require("datastorage")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Hooks = { installed = false, bypass = false, from_menu = false }

local function enabled()
    local ok, Config = pcall(require, "enhancer_config")
    if not ok then return true end
    return Config.get(Config.store(G_reader_settings), "reader_panel")
end

local function disabledByFile()
    return lfs.attributes(DataStorage:getDataDir() .. "/enhancer.disabled", "mode") == "file"
end

local function wanted(ui)
    if Hooks.bypass or disabledByFile() or not enabled() then return false end
    local Panel = require("enhancer_reader_panel")
    return Panel.supported(ui)
end

local function wrap(class, name, make)
    local orig = class[name]
    if type(orig) ~= "function" then
        logger.warn("[enhancer] reader hooks:", name, "not found, skipping")
        return nil
    end
    class[name] = make(orig)
    return orig
end

function Hooks.install()
    if Hooks.installed then return true end
    local ok_menu, ReaderMenu = pcall(require, "apps/reader/modules/readermenu")
    local ok_config, ReaderConfig = pcall(require, "apps/reader/modules/readerconfig")
    if not (ok_menu and ok_config) then
        logger.warn("[enhancer] reader hooks: reader modules not found, panel off")
        return false
    end
    local Panel = require("enhancer_reader_panel")

    -- The stock top menu (all of KOReader's menus) and bottom panel, for "All KOReader menus" / "All reading settings".
    local stock_show_menu = wrap(ReaderMenu, "onShowMenu", function(orig)
        return function(self, tab_index, do_not_show)
            logger.dbg("[enhancer] reader hooks: onShowMenu")
            if do_not_show or not wanted(self.ui) then return orig(self, tab_index, do_not_show) end
            local ok, opened = pcall(Panel.open, self.ui)
            if ok and opened then return true end
            if not ok then logger.err("[enhancer] reader panel failed, using the stock menu:", opened) end
            return orig(self, tab_index, do_not_show)
        end
    end)
    local stock_show_config = wrap(ReaderConfig, "onShowConfigMenu", function(orig)
        return function(self, ...)
            if not wanted(self.ui) then return orig(self, ...) end
            -- Sent by the tap/swipe opener just before onShowMenu: the panel covers it.
            logger.dbg("[enhancer] reader hooks: ShowConfigMenu, from_menu =", Hooks.from_menu)
            if Hooks.from_menu then return true end
            local ok, opened = pcall(Panel.open, self.ui, "aa")
            if ok and opened then return true end
            if not ok then logger.err("[enhancer] reader panel failed, using the stock panel:", opened) end
            return orig(self, ...)
        end
    end)
    -- The openers that send ShowConfigMenu first.
    for _i, name in ipairs({ "onTapShowMenu", "onSwipeShowMenu", "onPressMenu" }) do
        wrap(ReaderMenu, name, function(orig)
            return function(self, ...)
                Hooks.from_menu = true
                local results = { pcall(orig, self, ...) }
                Hooks.from_menu = false
                if not results[1] then error(results[2], 0) end
                return unpack(results, 2, table.maxn(results))
            end
        end)
    end

    -- In a book, the bookshelf button in KOReader's menu bar goes back to BookOrbit instead of opening the
    -- "This book" sheet (which stays under the panel's more button). BookOrbit's tab is a plain table in the
    -- built tab list, found by its icon, so its callback is swapped after each build of the list.
    wrap(ReaderMenu, "setUpdateItemTable", function(orig)
        return function(self, ...)
            local results = { orig(self, ...) }
            pcall(function()
                local bo = self.ui and self.ui.bookorbit
                local icon = bo and bo.menuBarIconName and bo:menuBarIconName()
                if not icon or disabledByFile() then return end
                for _i, tab in ipairs(self.tab_item_table or {}) do
                    if tab.icon == icon and not tab._enh_shelf then
                        tab._enh_shelf = true
                        local stock = tab.callback
                        tab.callback = function(...)
                            if bo:isLoggedIn() and self.ui.document then
                                require("enhancer_reader_panel").goLibrary(self.ui)
                                return
                            end
                            if stock then return stock(...) end
                        end
                    end
                end
            end)
            return unpack(results, 1, table.maxn(results))
        end
    end)

    -- The table of contents' top-left button is KOReader's options menu, drawn as a hamburger. It is the way
    -- to search the contents, so it becomes a magnifying glass that searches; holding it still opens the
    -- options (expand, collapse, page numbers...).
    local ok_toc, ReaderToc = pcall(require, "apps/reader/modules/readertoc")
    if ok_toc then
        wrap(ReaderToc, "onShowToc", function(orig)
            return function(self, ...)
                local results = { orig(self, ...) }
                pcall(function()
                    local menu = self.toc_menu
                    if disabledByFile() or not enabled() or not (menu and menu.title_bar) then return end
                    menu.title_bar:setLeftIcon("appbar.search")
                    menu.onLeftButtonTap = function() self:searchToc() end
                    menu.onLeftButtonHold = function() self:showTocDialog() end
                end)
                return unpack(results, 1, table.maxn(results))
            end
        end)
    end

    Panel.stock.menu = function(ui)
        Hooks.bypass = true
        local ok, err = pcall(function() ui.menu:onShowMenu() end)
        Hooks.bypass = false
        if not ok then logger.err("[enhancer] reader panel: stock menu failed:", err) end
    end
    Panel.stock.config = function(ui)
        Hooks.bypass = true
        local ok, err = pcall(function() ui.config:onShowConfigMenu() end)
        Hooks.bypass = false
        if not ok then logger.err("[enhancer] reader panel: stock settings failed:", err) end
    end
    if not (stock_show_menu and stock_show_config) then
        logger.warn("[enhancer] reader hooks: part of the stock menu code wasn't found; Advanced entries may not work")
    end
    Hooks.installed = true
    logger.info("[enhancer] reader hooks: reading panel installed")
    return true
end

return Hooks
