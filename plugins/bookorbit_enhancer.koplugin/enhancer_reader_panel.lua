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
    -- Time left at the reader's own pace (the statistics plugin's average seconds per page).
    local seconds_left
    local avg = ui.statistics and tonumber(ui.statistics.avg_time)
    if avg and avg > 0 and page and total then seconds_left = math.max(0, total - page) * avg end
    return { title = title, page = page, total = total, chapter = chapter, fraction = fraction,
        seconds_left = seconds_left }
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

local FONTS_PER_PAGE = 4

local function fontFaces()
    local ok, faces = pcall(function()
        local cre = require("document/credocument"):engineInit()
        return cre.getFontFaces()
    end)
    if not ok or type(faces) ~= "table" then return {} end
    local list = {}
    for _i, face in ipairs(faces) do list[#list + 1] = face end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    return list
end

local function currentFont(ui)
    return (ui.font and ui.font.font_face) or configurable(ui).font_face
end

local function agoText(at)
    local seconds = math.max(0, os.time() - (at or 0))
    if seconds < 90 then return _("just now") end
    if seconds < 3600 then return T(_("%1 min ago"), math.floor(seconds / 60 + 0.5)) end
    if seconds < 86400 then return T(_("%1 h ago"), math.floor(seconds / 3600 + 0.5)) end
    return T(_("%1 d ago"), math.floor(seconds / 86400 + 0.5))
end

local function timeLeftText(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 1 then return _("less than a minute left") end
    if minutes < 60 then return T(_("%1 min left"), minutes) end
    return T(_("%1 h %2 min left"), math.floor(minutes / 60), minutes % 60)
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
    -- Every button looks alike; the one whose sheet is open gets a short bar under it, nothing else.
    local function mark(button, on)
        if not on then return button end
        local size = button:getSize()
        local bar_w, bar_h = px(20), math.max(2, px(3))
        return BoardUI.overlay(size.w, size.h, {
            { widget = button },
            { widget = BoardUI.rect(bar_w, bar_h, INK.black, math.floor(bar_h / 2)), x = math.floor((size.w - bar_w) / 2), y = size.h - px(7) },
        })
    end
    local sun = mark(MenuUI.iconButton("sun", { kind = "brightness" }, { size = 22 }), page.view == "light")
    local aa_w, aa_h = px(44), px(44)
    local aa = mark(BoardUI.hit(hstack({ w = aa_w, h = aa_h }, { flex(0), text("Aa", { s = 18, b = true }), flex(0) }), { kind = "aa" }),
        page.view == "aa" or page.view == "fonts")
    local more = mark(MenuUI.iconButton("ellipsis", { kind = "more" }, { size = 22 }), page.view == "more")
    local search = MenuUI.iconButton("search", { kind = "search" }, { size = 22 })
    local toc = MenuUI.iconButton("list", { kind = "toc" }, { size = 22 })
    local right_w = toc:getSize().w + search:getSize().w + sun:getSize().w + aa_w + more:getSize().w
    local title_w = sw - mx - back:getSize().w - right_w - mx
    local title = vstack({ w = title_w }, {
        text(st.title or "", { s = 16, b = true, w = title_w, data = true }),
        st.chapter and st.chapter ~= "" and text(st.chapter, { s = 12, col = INK.g4, w = title_w, data = true }) or false,
    })
    local top = hstack({ w = sw, h = top_h }, {
        space(math.max(1, mx - MenuUI.tapInset(26)), 1), back, title, flex(0), toc, search, sun, aa, more, space(math.max(1, mx - math.floor(px(44) / 4)), 1),
    })
    band(0, top_h, top, false)

    -- ---- the bottom: the bar, or a sheet
    local bottom_y
    if page.view == "aa" or page.view == "more" or page.view == "light" or page.view == "fonts" or page.view == "history" then
        local iw = sw - 2 * mx
        local rows = {}
        if page.view == "history" then
            local back_b = MenuUI.iconButton("chevron-left", { kind = "view", view = false }, { size = 22, sw = 2.25 })
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, { back_b, text(_("Previous positions"), { s = 18, b = true }), flex(0) })
            local list = Panel.positions(ui)
            for index = 1, #list do
                local entry = list[index]
                rows[#rows + 1] = MenuUI.row(iw, { h = 52, label = T(_("Page %1"), entry.page or "?"),
                    sub = (entry.chapter and entry.chapter ~= "" and (entry.chapter .. " · ") or "") .. agoText(entry.at),
                    sub_data = true, action = { kind = "goto", index = index } })
            end
            if #list == 0 then rows[#rows + 1] = text(_("Nothing yet. Jumps you make from here are kept."), { s = 14, col = INK.g4, w = iw }) end
            if #list > 0 then
                rows[#rows + 1] = MenuUI.row(iw, { h = 44, icon = "trash", label = _("Clear this list"), action = { kind = "clear_positions" } })
            end
        elseif page.view == "fonts" then
            local back_b = MenuUI.iconButton("chevron-left", { kind = "view", view = "aa" }, { size = 22, sw = 2.25 })
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, { back_b, text(_("Font"), { s = 18, b = true }), flex(0) })
        elseif page.view == "light" then
            -- Brightness and warmth, one line each, no title.
            for _i, row in ipairs(require("enhancer_light").rows(iw)) do rows[#rows + 1] = row end
        elseif page.view == "more" then
            local close = MenuUI.iconButton("x", { kind = "view", view = false })
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, { text(_("More"), { s = 18, b = true }), flex(0), close })
        end
        if page.view == "fonts" then
            local faces = fontFaces()
            local pages = math.max(1, math.ceil(#faces / FONTS_PER_PAGE))
            page.font_page = math.max(1, math.min(page.font_page or 1, pages))
            local current = currentFont(ui)
            for index = (page.font_page - 1) * FONTS_PER_PAGE + 1, math.min(#faces, page.font_page * FONTS_PER_PAGE) do
                rows[#rows + 1] = MenuUI.row(iw, { label = faces[index], radio = faces[index] == current, h = 44,
                    action = { kind = "font", face = faces[index] } })
            end
            if pages > 1 then
                rows[#rows + 1] = hstack({ w = iw, h = px(40) }, {
                    flex(0), MenuUI.iconButton("chevron-left", { kind = "fonts_page", delta = -1 }, { size = 20 }),
                    text(T(_("%1 / %2"), page.font_page, pages), { s = 15, b = true }),
                    MenuUI.iconButton("chevron-right", { kind = "fonts_page", delta = 1 }, { size = 20 }), flex(0),
                })
            end
        elseif page.view == "aa" then
            local size = configurable(ui).font_size or defaults("DCREREADER_CONFIG_DEFAULT_FONT_SIZE") or 22
            local smaller, bigger = nextFontSize(ui, -1), nextFontSize(ui, 1)
            local label_w = px(120)
            -- One line each: the label, then its control.
            rows[#rows + 1] = hstack({ w = iw, h = px(52) }, {
                text(_("Text size"), { s = 16, w = label_w }), flex(0),
                MenuUI.stepper(size, nil, smaller and { kind = "size", value = smaller } or nil, bigger and { kind = "size", value = bigger } or nil),
            })
            local spacing, edge = {}, {}
            for _i, c in ipairs(lineSpacings()) do spacing[#spacing + 1] = c.label end
            for _i, c in ipairs(margins()) do edge[#edge + 1] = c.label end
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, {
                text(_("Spacing"), { s = 16, w = label_w }),
                MenuUI.segmented(iw - label_w, spacing, selectedSpacing(ui), function(index) return { kind = "spacing", index = index } end),
            })
            rows[#rows + 1] = hstack({ w = iw, h = px(44) }, {
                text(_("Margins"), { s = 16, w = label_w }),
                MenuUI.segmented(iw - label_w, edge, selectedMargins(ui), function(index) return { kind = "margins", index = index } end),
            })
            rows[#rows + 1] = MenuUI.row(iw, { label = _("Font"), value = currentFont(ui), chevron = true, h = 48, action = { kind = "view", view = "fonts" } })
            rows[#rows + 1] = MenuUI.row(iw, { label = _("All reading settings"), chevron = true, h = 44, action = { kind = "stock_config" } })
        elseif page.view == "more" then
            rows[#rows + 1] = MenuUI.row(iw, { icon = "book-open", label = _("This book in BookOrbit"), sub = _("Sync status and reading position"), chevron = true, action = { kind = "this_book" } })
            rows[#rows + 1] = MenuUI.row(iw, { icon = "list", label = _("All KOReader menus"), sub = _("Navigation, tools, search, settings"), chevron = true, action = { kind = "stock_menu" } })
            rows[#rows + 1] = MenuUI.row(iw, { icon = "sliders-horizontal", label = _("All reading settings"), sub = _("The full font, layout and display panel"), chevron = true, action = { kind = "stock_config" } })
        end
        local items = {}
        for _i, row in ipairs(rows) do
            if #items > 0 then items[#items + 1] = space(nil, px(page.view == "more" and 10 or 3)) end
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
        if info ~= "" and st.seconds_left then info = info .. " · " .. timeLeftText(st.seconds_left) end
        -- "Log": where you were before your jumps (see Panel.mark). Plain, like the top buttons.
        local log_button = BoardUI.hit(hstack({ h = px(36) }, { BoardUI.icon("rotate-ccw", px(18), { sw = 2.25 }), space(px(6), 1),
            text(_("Log"), { s = 14, b = true }) }), { kind = "view", view = "history" })
        local column = vstack({ w = sw, pad = { px(8), 0, 0, 0 } }, {
            hstack({ w = sw, h = track_row_h }, { space(math.max(1, mx - MenuUI.tapInset(22)), 1), prev_b, bar, next_b }),
            space(nil, px(4)),
            BoardUI.overlay(sw, px(36), {
                { widget = text(info, { s = 14, col = INK.g4, w = sw, align = "center" }), x = 0, y = px(2) },
                { widget = log_button, x = sw - mx - log_button:getSize().w, y = 0 },
            }),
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
    require("enhancer_light").enableDrag(ReaderPanel)   -- the brightness sheet's bars can be dragged
    -- Only the bars are drawn; the book shows through between them.
    function ReaderPanel:paintTo(bb, x, y)
        self[1]:paintTo(bb, x, y)
    end
    -- A sheet that gets smaller (Aa to Light) leaves the old one's pixels on the page, which isn't redrawn
    -- unless it's marked dirty too, so a redraw covers the book as well.
    function ReaderPanel:refresh(mode)
        self:rebuild()
        UIManager:setDirty("all", function() return mode or "ui", self.dimen end)
    end
    -- The panel can't outlive what it's over.
    function ReaderPanel:onSuspend() self:close() end
    function ReaderPanel:onSetDimensions() self:close() end
    function ReaderPanel:onCloseDocument() self:close() end
    function ReaderPanel:onExit() self:close() end
    function ReaderPanel:onRestart() self:close() end
    return ReaderPanel
end

--- Closes the book and goes back to BookOrbit (home, when it is set as home, as it is after any book).
function Panel.goLibrary(ui)
    pcall(function() ui.menu:onCloseReaderMenu() end)
    pcall(function() ui:handleEvent(Event:new("CloseConfigMenu")) end)
    UIManager:nextTick(function()
        local file = ui.document and ui.document.file
        ui:onClose()
        ui:showFileManager(file)
    end)
end

-- A log of where you were in each book before a jump (the progress bar, the chapter buttons, the contents).
-- Nothing stays on the screen: "Log" on the bottom bar lists them, newest first, and a
-- tap goes back. Kept per book in the plugin's settings, the last MAX_POSITIONS, by XPointer so a font
-- change doesn't move them.
local MAX_POSITIONS, MAX_BOOKS = 6, 40

local function positionStore()
    local store = G_reader_settings:readSetting("bookorbit_enhancer")
    if not store then store = {}; G_reader_settings:saveSetting("bookorbit_enhancer", store) end
    store.positions = store.positions or {}
    return store.positions
end

local function entryNow(ui)
    local xp = ui.document and try(function() return ui.document:getXPointer() end)
    if not xp then return nil end
    local page = try(function() return ui:getCurrentPage() end)
    local chapter = page and ui.toc and try(function() return ui.toc:getTocTitleByPage(page) end) or nil
    return { xp = xp, page = page, chapter = chapter, at = os.time() }
end

--- Adds the current spot to the book's log (call just before leaving it).
function Panel.mark(ui)
    local file = ui.document and ui.document.file
    local entry = file and entryNow(ui)
    if not entry then return end
    local all = positionStore()
    local list = all[file] or { }
    if list[1] and list[1].page == entry.page then list[1].at = entry.at; all[file] = list; return end
    table.insert(list, 1, entry)
    while #list > MAX_POSITIONS do table.remove(list) end
    all[file] = list
    -- keep the log of the most recently used books only
    local files = {}
    for name, l in pairs(all) do files[#files + 1] = { name = name, at = l[1] and l[1].at or 0 } end
    if #files > MAX_BOOKS then
        table.sort(files, function(x, y) return x.at > y.at end)
        for i = MAX_BOOKS + 1, #files do all[files[i].name] = nil end
    end
end

--- Logged spots of this book other than the one you are on, newest first.
function Panel.positions(ui)
    local file = ui.document and ui.document.file
    local now = try(function() return ui:getCurrentPage() end)
    local out = {}
    for _i, entry in ipairs(file and positionStore()[file] or {}) do
        if entry.page ~= now and #out < MAX_POSITIONS then out[#out + 1] = entry end
    end
    return out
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
    elseif kind == "brightness" and not require("enhancer_features").on("feat_light") then
        -- The light sheet is switched off in Settings: KOReader's own dialog (Device:showLightDialog goes to it too).
        pcall(function() require("device"):showLightDialog() end)
    elseif kind == "aa" or kind == "more" or kind == "brightness" then
        if kind == "brightness" then kind = "light" end
        -- The button of the sheet that is up closes it (Aa also closes its font list).
        local open = page.view == kind or (kind == "aa" and page.view == "fonts")
        if open then page.view = nil else page.view = kind end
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
    elseif kind == "font" then
        ui:handleEvent(Event:new("SetFont", action.face))
        page:refresh()
    elseif kind == "fonts_page" then
        page.font_page = (page.font_page or 1) + action.delta
        page:refresh()
    elseif kind == "search" then
        page:close()
        UIManager:nextTick(function() ui:handleEvent(Event:new("ShowFulltextSearchInput")) end)
    elseif kind == "toc" then
        Panel.mark(ui)
        page:close()
        UIManager:nextTick(function() ui:handleEvent(Event:new("ShowToc")) end)
    elseif kind == "goto" then
        local entry = Panel.positions(ui)[action.index]
        if entry then
            Panel.mark(ui)               -- so this jump can be undone the same way
            ui:handleEvent(Event:new("GotoXPointer", entry.xp))
        end
        page.view = nil
        page:refresh()
    elseif kind == "clear_positions" then
        local file = ui.document and ui.document.file
        if file then positionStore()[file] = nil end
        page.view = "more"
        page:refresh()
    elseif kind == "seek" then
        Panel.mark(ui)
        local state_now = state(ui)
        if state_now.total then
            ui:handleEvent(Event:new("GotoPage", math.max(1, math.min(state_now.total, math.floor(action.fraction * state_now.total + 0.5)))))
        end
        page:refresh()
    elseif kind == "chapter" then
        Panel.mark(ui)
        ui:handleEvent(Event:new(action.delta < 0 and "GotoPrevChapter" or "GotoNextChapter"))
        page:refresh()
    elseif kind == "library" then
        page:close()
        Panel.goLibrary(ui)
    elseif kind == "this_book" then
        page:close()
        UIManager:nextTick(function()
            local bo = ui.bookorbit
            if bo and bo.openBookSheet then bo:openBookSheet() end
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
    pcall(function() require("enhancer_light").close() end)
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
