local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

-- Kill switch: create <koreader data dir>/enhancer.disabled to turn everything off.
local function isDisabled()
    return lfs.attributes(DataStorage:getDataDir() .. "/enhancer.disabled", "mode") == "file"
end

local Enhancer = WidgetContainer:extend{
    name = "bookorbit_enhancer",
    is_doc_only = false,
}

function Enhancer:init()
    if isDisabled() then
        logger.warn("[enhancer] disabled by enhancer.disabled")
        return
    end
    logger.info("[enhancer] loaded")
    require("enhancer_devinput").start()
    self.ui.menu:registerToMainMenu(self)
end

function Enhancer:addToMainMenu(menu_items)
    menu_items.bookorbit_enhancer = {
        text = _("BookOrbit Enhancer"),
        sorting_hint = "tools",
        callback = function()
            UIManager:show(InfoMessage:new{ text = _("KOReader BookOrbit Enhancer is loaded.") })
        end,
    }
end

return Enhancer
