--[[--
The download queue as a page (Settings > Enhancer > Queued downloads): each queued book with a button to
take it off, a few to a page, and Clear queue. Built like BookOrbit's other settings pages (MenuPage,
MenuUI). Spec: docs/spec/book-details-and-queue.md.
--]]
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local QueuePage = {}

local PER_PAGE = 7

function QueuePage.open(plugin, catalog, account)
    local MenuUI, BoardUI, BoardMetrics = require("bookorbit_menu_ui"), require("bookorbit_board_ui"), require("bookorbit_board_metrics")
    local MenuPage = require("bookorbit_menu_page")
    local Geom = require("ui/geometry")
    local Queue = require("enhancer_queue")
    local px = BoardMetrics.px
    local offset = 0

    local function build(page, sw, sh)
        local mx = MenuUI.mx()
        local w = sw - 2 * mx
        local iw = MenuUI.rowsIn(w)
        local list = Queue.list(account)
        if offset >= #list then offset = math.max(0, math.floor((#list - 1) / PER_PAGE) * PER_PAGE) end
        local rows = {}
        for i = offset + 1, math.min(#list, offset + PER_PAGE) do
            local entry = list[i]
            local authors = type(entry.authors) == "table" and table.concat(entry.authors, ", ") or nil
            local size = (entry.bytes or 0) > 0 and require("util").getFriendlySize(entry.bytes) or nil
            local sub = {}
            if authors and authors ~= "" then sub[#sub + 1] = authors end
            if entry.format then sub[#sub + 1] = tostring(entry.format):upper() end
            if size then sub[#sub + 1] = size end
            if (entry.tries or 0) > 0 then sub[#sub + 1] = T(_("%1 failed tries"), entry.tries) end
            rows[#rows + 1] = MenuUI.row(iw, { icon = "x", label = entry.title or tostring(entry.id),
                sub = table.concat(sub, " · "), sublines = 1, h = 58, action = { kind = "enh_unqueue", id = entry.id } })
        end
        local pager = {}
        if #list > PER_PAGE then
            pager[#pager + 1] = MenuUI.row(iw, { icon = "chevron-left", label = _("Previous books"),
                action = offset > 0 and { kind = "enh_qpage", delta = -1 } or nil })
            pager[#pager + 1] = MenuUI.row(iw, { icon = "chevron-right", label = T(_("Next books · page %1 of %2"), math.floor(offset / PER_PAGE) + 1, math.ceil(#list / PER_PAGE)),
                action = offset + PER_PAGE < #list and { kind = "enh_qpage", delta = 1 } or nil })
        end
        page.panel_rect = Geom:new{ x = 0, y = 0, w = sw, h = sh }
        local items = {
            MenuUI.pageHeader(w, _("Download queue"), { sub = #list == 0 and _("Nothing queued")
                or T(_("%1 books · tap one to take it off"), #list) }),
            BoardUI.space(nil, px(8)),
        }
        if #rows > 0 then items[#items + 1] = MenuUI.group(w, rows) end
        if #pager > 0 then
            items[#items + 1] = BoardUI.space(nil, px(12))
            items[#items + 1] = MenuUI.group(w, pager)
        end
        if #list > 0 then
            items[#items + 1] = BoardUI.space(nil, px(12))
            items[#items + 1] = MenuUI.group(w, { MenuUI.row(iw, { icon = "trash", label = _("Clear the queue"), action = { kind = "enh_qclear" } }) })
        end
        return BoardUI.vstack({ w = sw, h = sh, pad = { px(6), mx, px(12), mx } }, items)
    end

    local page = MenuPage:new{
        name = "enhancer_queue",
        build = build,
        on_action = function(pg, action)
            if type(action) ~= "table" then return true end
            local ok, err = pcall(function()
                if action.kind == "enh_unqueue" then
                    Queue.remove(account, action.id)
                    pg:refresh()
                elseif action.kind == "enh_qpage" then
                    offset = math.max(0, offset + action.delta * PER_PAGE)
                    pg:refresh()
                elseif action.kind == "enh_qclear" then
                    require("bookorbit_dialog_ui").confirm{ title = _("Clear the queue?"), text = _("Every queued book is taken off. Nothing is deleted."),
                        ok_label = _("Clear"), on_ok = function() Queue.clear(account); pg:refresh() end }
                end
            end)
            if not ok then logger.err("[enhancer] queue page action failed:", err) end
            return true
        end,
        plugin = plugin,
        catalog = catalog,
        gestures_data = plugin and plugin.gesturesData and plugin:gesturesData() or nil,
    }
    UIManager:show(page, "ui")
    return page
end

return QueuePage
