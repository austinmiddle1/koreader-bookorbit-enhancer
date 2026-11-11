--[[--
The reading panel: a top bar, a bottom bar and an "Aa" sheet, drawn with BookOrbit's widgets over the open
book, in place of KOReader's tab strip and bottom settings panel. Spec: docs/spec/reader-panel.md.

The panel is a MenuPage that is not full-screen and paints only its bars, so the book underneath stays
visible and re-renders live while a setting changes. Everything it does goes through KOReader's own events,
the way ConfigDialog does, so the stock panels show the same values.
--]]
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Panel = { current = nil }

-- ------------------------------------------------------------ what the book says
local function try(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    return nil
end

local function state(ui)
    local doc = ui.document
    local props = ui.doc_props or {}
    local title = props.display_title or props.title
    if not title or title == "" then title = (doc.file or ""):gsub(".*/", ""):gsub("%.[^%.]+$", "") end
    local page = try(function() return ui:getCurrentPage() end)
    local total = try(function() return doc:getPageCount() end)
    local chapter = page and ui.toc and try(function() return ui.toc:getTocTitleByPage(page) end) or nil
    local fraction = (page and total and total > 0) and math.min(1, math.max(0, page / total)) or 0
    return { title = title, page = page, total = total, chapter = chapter, fraction = fraction }
end

local function configurable(ui)
    return ui.document and ui.document.configurable or {}
end

-- ------------------------------------------------------------ the settings, applied as ConfigDialog does
local function apply(ui, name, event, value)
    ui:handleEvent(Event:new("ConfigChange", name, value))
    ui:handleEvent(Event:new(event, value))
end

local function defaults(name) return G_defaults:readSetting(name) end

local function fontSizes()
    return defaults("DCREREADER_CONFIG_FONT_SIZES") or { 12, 16, 20, 22, 24, 26, 28, 30, 34, 38, 44 }
end

-- The size one step up (+1) or down (-1) from the current one, or nil at the end of the list.
local function nextFontSize(ui, direction)
    local sizes = fontSizes()
    local current = configurable(ui).font_size or defaults("DCREREADER_CONFIG_DEFAULT_FONT_SIZE") or 22
    local index
    for i, size in ipairs(sizes) do
        if size <= current then index = i end
    end
    index = (index or 1) + direction
    return sizes[index]
end

local function lineSpacings()
    return {
        { label = _("Tight"), value = defaults("DCREREADER_CONFIG_LINE_SPACE_PERCENT_SMALL") or 90 },
        { label = _("Normal"), value = defaults("DCREREADER_CONFIG_LINE_SPACE_PERCENT_MEDIUM") or 100 },
        { label = _("Loose"), value = defaults("DCREREADER_CONFIG_LINE_SPACE_PERCENT_LARGE") or 120 },
    }
end

local function margins()
    return {
        { label = _("Narrow"), value = defaults("DCREREADER_CONFIG_H_MARGIN_SIZES_SMALL") or { 5, 5 } },
        { label = _("Normal"), value = defaults("DCREREADER_CONFIG_H_MARGIN_SIZES_MEDIUM") or { 10, 10 } },
        { label = _("Wide"), value = defaults("DCREREADER_CONFIG_H_MARGIN_SIZES_XX_LARGE") or { 25, 25 } },
    }
end

local function selectedSpacing(ui)
    local current = configurable(ui).line_spacing
    for i, choice in ipairs(lineSpacings()) do
        if choice.value == current then return i end
    end
end

local function selectedMargins(ui)
    local current = configurable(ui).h_page_margins
    if type(current) ~= "table" then return nil end
    for i, choice in ipairs(margins()) do
        if choice.value[1] == current[1] and choice.value[2] == current[2] then return i end
    end
end

-- ------------------------------------------------------------ drawing
local function build(page, sw, sh)
    local BoardUI = require("bookorbit_board_ui")
    local BoardMetrics = require("bookorbit_board_metrics")
    local MenuUI = require("bookorbit_menu_ui")
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local text, vstack, hstack, space, flex = BoardUI.text, BoardUI.vstack, BoardUI.hstack, BoardUI.space, BoardUI.flex
    local ui = page.ui
    local st = state(ui)
    local mx = MenuUI.mx()
    local hair = math.max(1, px(1.5))
    local layers = {}

    -- A white band with a rule along one edge, holding `content`.
    local function band(y, h, content, rule_at_top)
        layers[#layers + 1] = { widget = BoardUI.rect(sw, h, INK.white), x = 0, y = y }
        layers[#layers + 1] = { widget = content, x = 0, y = y }
        layers[#layers + 1] = { widget = BoardUI.rect(sw, hair, INK.black), x = 0, y = rule_at_top and y or (y + h - hair) }
    end

    -- ---- top bar
    local top_h = px(64)
    local back = MenuUI.iconButton("chevron-left", { kind = "library" }, { size = 26, sw = 2.25 })
    local sun = MenuUI.iconButton("sun", { kind = "brightness" }, { size = 22 })
    local aa_w, aa_h = px(54), px(40)
    local aa = BoardUI.hit(BoardUI.box({ w = aa_w, h = aa_h, radius = px(10), border = hair, border_col = INK.black,
        bg = page.view == "aa" and INK.black or INK.white },
        hstack({ w = aa_w, h = aa_h }, { flex(0), text("Aa", { s = 17, b = true, col = page.view == "aa" and INK.white or INK.black }), flex(0) })),
        { kind = "aa" })
    local more = MenuUI.iconButton("ellipsis", { kind = "more" }, { size = 22 })
    local right_w = sun:getSize().w + aa_w + more:getSize().w + px(16)
    local title_w = sw - mx - back:getSize().w - right_w - mx
    local title = vstack({ w = title_w }, {
        text(st.title or "", { s = 16, b = true, w = title_w, data = true }),
        st.chapter and st.chapter ~= "" and text(st.chapter, { s = 12, col = INK.g4, w = title_w, data = true }) or false,
    })
    local top = hstack({ w = sw, h = top_h }, {
        space(math.max(1, mx - MenuUI.tapInset(26)), 1), back, title, flex(0), sun, space(px(8), 1), aa, space(px(8), 1), more, space(math.max(1, mx - math.floor(px(44) / 4)), 1),
    })
    band(0, top_h, top, false)

    -- ---- the bottom: the bar, or a sheet
    local bottom_y
    if page.view == "aa" or page.view == "more" or page.view == "light" then
        local iw = sw - 2 * mx
        local rows = {}
        if page.view == "light" then
            -- Brightness and warmth, one line each, no title.
            for _i, row in ipairs(require("enhancer_light").rows(iw)) do rows[#rows + 1] = row end
        else
            local title_text = page.view == "aa" and _("Reading") or _("More")
            local close = MenuUI.iconButton("x", { kind = "view", view = false })
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, { text(title_text, { s = 18, b = true }), flex(0), close })
        end
        if page.view == "aa" then
            local size = configurable(ui).font_size or defaults("DCREREADER_CONFIG_DEFAULT_FONT_SIZE") or 22
            local smaller, bigger = nextFontSize(ui, -1), nextFontSize(ui, 1)
            rows[#rows + 1] = hstack({ w = iw, h = px(56) }, {
                text(_("Text size"), { s = 16 }), flex(0),
                MenuUI.stepper(size, nil, smaller and { kind = "size", value = smaller } or nil, bigger and { kind = "size", value = bigger } or nil),
            })
            local spacing = {}
            for _i, c in ipairs(lineSpacings()) do spacing[#spacing + 1] = c.label end
            rows[#rows + 1] = vstack({ w = iw }, {
                text(_("Line spacing"), { s = 16, w = iw }), space(nil, px(6)),
                MenuUI.segmented(iw, spacing, selectedSpacing(ui), function(index) return { kind = "spacing", index = index } end),
            })
            local edge = {}
            for _i, c in ipairs(margins()) do edge[#edge + 1] = c.label end
            rows[#rows + 1] = vstack({ w = iw }, {
                text(_("Margins"), { s = 16, w = iw }), space(nil, px(6)),
                MenuUI.segmented(iw, edge, selectedMargins(ui), function(index) return { kind = "margins", index = index } end),
            })
            rows[#rows + 1] = MenuUI.row(iw, { label = _("All reading settings"), chevron = true, action = { kind = "stock_config" } })
        elseif page.view == "more" then
            rows[#rows + 1] = MenuUI.row(iw, { icon = "list", label = _("All KOReader menus"), sub = _("Navigation, tools, search, settings"), chevron = true, action = { kind = "stock_menu" } })
            rows[#rows + 1] = MenuUI.row(iw, { icon = "sliders-horizontal", label = _("All reading settings"), sub = _("The full font, layout and display panel"), chevron = true, action = { kind = "stock_config" } })
        end
        local items = {}
        for _i, row in ipairs(rows) do
            if #items > 0 then items[#items + 1] = space(nil, px(page.view == "light" and 4 or 10)) end
            items[#items + 1] = row
        end
        local body = vstack({ w = iw }, items)
        local sheet_h = px(10) + body:getSize().h + px(14)
        bottom_y = sh - sheet_h
        band(bottom_y, sheet_h, vstack({ w = sw, pad = { px(10), mx, px(14), mx } }, { body }), true)
    else
        local bar_h = px(96)
        local nav = px(44)
        local track_w = sw - 2 * mx - 2 * nav
        local filled = math.floor(track_w * st.fraction)
        local track_h = math.max(3, px(4))
        local knob = px(14)
        local prev_b = MenuUI.iconButton("chevrons-left", { kind = "chapter", delta = -1 }, { size = 22 })
        local next_b = MenuUI.iconButton("chevrons-right", { kind = "chapter", delta = 1 }, { size = 22 })
        -- The bar: a thin track, the part read in black, a knob; tapping it jumps there.
        local track_row_h = px(36)
        local layers_bar = {
            { widget = BoardUI.rect(track_w, track_h, INK.gc), x = 0, y = math.floor((track_row_h - track_h) / 2) },
            { widget = BoardUI.rect(math.max(1, filled), track_h, INK.black), x = 0, y = math.floor((track_row_h - track_h) / 2) },
            { widget = BoardUI.circle(knob, { bg = INK.black }, space(1, 1)), x = math.min(track_w - knob, math.max(0, filled - math.floor(knob / 2))), y = math.floor((track_row_h - knob) / 2) },
        }
        local cells = 24
        local cell_w = math.floor(track_w / cells)
        for i = 1, cells do
            layers_bar[#layers_bar + 1] = {
                widget = BoardUI.hit(space(cell_w, track_row_h), { kind = "seek", fraction = (i - 0.5) / cells }),
                x = (i - 1) * cell_w, y = 0,
            }
        end
        local bar = BoardUI.overlay(track_w, track_row_h, layers_bar)
        local info = st.page and st.total
            and T(_("Page %1 of %2 · %3%"), st.page, st.total, math.floor(st.fraction * 100 + 0.5)) or ""
        local column = vstack({ w = sw, pad = { px(8), 0, 0, 0 } }, {
            hstack({ w = sw, h = track_row_h }, { space(math.max(1, mx - MenuUI.tapInset(22)), 1), prev_b, bar, next_b }),
            space(nil, px(4)),
            text(info, { s = 14, col = INK.g4, w = sw, align = "center" }),
        })
        bottom_y = sh - bar_h
        band(bottom_y, bar_h, column, true)
    end

    -- ---- the page between: a tap on it closes the panel
    layers[#layers + 1] = {
        widget = BoardUI.hit(space(sw, math.max(1, bottom_y - top_h - hair)), { kind = "close" }),
        x = 0, y = top_h,
    }
    return BoardUI.overlay(sw, sh, layers)
end

-- ------------------------------------------------------------ the widget
local ReaderPanel
local function class()
    if ReaderPanel then return ReaderPanel end
    local MenuPage = require("bookorbit_menu_page")
    ReaderPanel = MenuPage:extend{ name = "enhancer_reader_panel", covers_fullscreen = false }
    -- Only the bars are drawn; the book shows through between them.
    function ReaderPanel:paintTo(bb, x, y)
        self[1]:paintTo(bb, x, y)
    end
    -- The panel can't outlive what it's over.
    function ReaderPanel:onSuspend() self:close() end
    function ReaderPanel:onSetDimensions() self:close() end
    function ReaderPanel:onCloseDocument() self:close() end
    function ReaderPanel:onExit() self:close() end
    function ReaderPanel:onRestart() self:close() end
    return ReaderPanel
end

function Panel.isOpen() return Panel.current ~= nil and not Panel.current.closed end

-- Hooks give these: opening the stock menus again, without coming back here.
Panel.stock = { menu = nil, config = nil }

local function onAction(page, action)
    local ui = page.ui
    local kind = action.kind
    if require("enhancer_light").handle(action) then
        page:refresh()
        return
    end
    if kind == "close" then
        page:close()
    elseif kind == "view" then
        page.view = action.view or nil
        page:refresh()
    elseif kind == "aa" or kind == "more" or kind == "brightness" then
        if kind == "brightness" then kind = "light" end
        page.view = page.view == kind and nil or kind
        page:refresh()
    elseif kind == "size" then
        apply(ui, "font_size", "SetFontSize", action.value)
        page:refresh()
    elseif kind == "spacing" then
        apply(ui, "line_spacing", "SetLineSpace", lineSpacings()[action.index].value)
        page:refresh()
    elseif kind == "margins" then
        apply(ui, "h_page_margins", "SetPageHorizMargins", margins()[action.index].value)
        page:refresh()
    elseif kind == "seek" then
        local state_now = state(ui)
        if state_now.total then
            ui:handleEvent(Event:new("GotoPage", math.max(1, math.min(state_now.total, math.floor(action.fraction * state_now.total + 0.5)))))
        end
        page:refresh()
    elseif kind == "chapter" then
        ui:handleEvent(Event:new(action.delta < 0 and "GotoPrevChapter" or "GotoNextChapter"))
        page:refresh()
    elseif kind == "library" then
        page:close()
        UIManager:nextTick(function()
            local file = ui.document and ui.document.file
            ui:onClose()
            ui:showFileManager(file)
        end)
    elseif kind == "stock_menu" or kind == "stock_config" then
        page:close()
        UIManager:nextTick(function()
            local open = kind == "stock_menu" and Panel.stock.menu or Panel.stock.config
            if open then open(ui) end
        end)
    end
end

--- Opens the panel over the book. view: nil for the bars, "aa" for the sheet. Returns false if it can't.
function Panel.open(ui, view)
    if Panel.isOpen() then return true end
    local ok, MenuPage = pcall(require, "bookorbit_menu_page")
    if not ok or not MenuPage then return false end
    local Class = class()
    local fine, page = pcall(function()
        local p = Class:new{
            build = build,
            on_action = onAction,
            on_page_key = function(pg, delta)
                pg:close()
                ui:handleEvent(Event:new("GotoViewRel", delta))
            end,
            on_close = function()
                Panel.current = nil
                UIManager:setDirty("all", "ui")
            end,
            ui = ui,
            view = view,
        }
        return p
    end)
    if not fine or not page then
        logger.err("[enhancer] reader panel: couldn't build:", page)
        return false
    end
    Panel.current = page
    UIManager:show(page, "ui")
    return true
end

function Panel.close()
    if Panel.isOpen() then Panel.current:close() end
end

--- Whether the panel can stand in for the stock menus for this reader.
function Panel.supported(ui)
    if not (ui and ui.document and ui.rolling) then return false end  -- reflowable books only (EPUB and the like)
    local ok = pcall(require, "bookorbit_menu_page")
    return ok
end

return Panel
