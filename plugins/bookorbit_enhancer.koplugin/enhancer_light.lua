--[[--
A compact frontlight sheet: brightness and warmth on one line each, hung from the bottom edge, in
BookOrbit's widgets. It replaces KOReader's centred frontlight dialog (Device:showLightDialog, which the
Light gesture, BookOrbit's Light tile and others call) and also sits inside the reading panel.

Levels are set the way the stock widget does (frontlightwidget.lua): setIntensity / toggleFrontlight, native
warmth through fromNativeWarmth, then updateResumeFrontlightState so the level survives suspend.
--]]
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local Light = {}

local CELLS = 20

local function powerd() return Device:getPowerDevice() end

-- ------------------------------------------------------------ levels
local function brightness()
    local p = powerd()
    local cur = p:frontlightIntensity()
    return { cur = cur, min = p.fl_min, max = p.fl_max, on = p:isFrontlightOn() }
end

local function warmth()
    if not Device:hasNaturalLight() then return nil end
    local p = powerd()
    return { cur = p:toNativeWarmth(p:frontlightWarmth()), min = p.fl_warmth_min, max = p.fl_warmth_max }
end

local function setBrightness(value)
    local p = powerd()
    if value <= p.fl_min then
        if p:isFrontlightOn() then p:toggleFrontlight() end
    else
        p:setIntensity(value)
    end
    p:updateResumeFrontlightState()
end

local function setWarmth(value)
    local p = powerd()
    p:setWarmth(p:fromNativeWarmth(value))
    p:updateResumeFrontlightState()
end

-- ------------------------------------------------------------ drawing
-- The rows of the sheet (nothing else), for the standalone sheet and for the reading panel. iw: row width.
function Light.rows(iw)
    local BoardUI = require("bookorbit_board_ui")
    local BoardMetrics = require("bookorbit_board_metrics")
    local MenuUI = require("bookorbit_menu_ui")
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local text, hstack, space, flex = BoardUI.text, BoardUI.hstack, BoardUI.space, BoardUI.flex
    local rows = {}

    local function line(icon_name, icon_action, level, which, label)
        local row_h = px(44)
        local btn = px(44)
        local ext_w = px(48)                  -- the Min and Max pills
        local value_w = px(48)
        local track_w = iw - 3 * btn - 2 * ext_w - value_w
        local frac = (level.max > level.min) and (level.cur - level.min) / (level.max - level.min) or 0
        frac = math.min(1, math.max(0, frac))
        local filled = math.floor(track_w * frac)
        local track_h = math.max(3, px(4))
        local knob = px(18)                   -- a finger-sized handle to drag
        local y0 = math.floor((row_h - track_h) / 2)
        local bar_layers = {
            { widget = BoardUI.rect(track_w, track_h, INK.gc), x = 0, y = y0 },
            { widget = BoardUI.rect(math.max(1, filled), track_h, INK.black), x = 0, y = y0 },
            { widget = BoardUI.circle(knob, { bg = INK.black }, space(1, 1)),
                x = math.min(track_w - knob, math.max(0, filled - math.floor(knob / 2))), y = math.floor((row_h - knob) / 2) },
        }
        -- Taps anywhere on the bar set that level (dragging is handled by the page: Light.enableDrag).
        local cell_w = math.floor(track_w / CELLS)
        for i = 1, CELLS do
            bar_layers[#bar_layers + 1] = {
                widget = BoardUI.hit(space(cell_w, row_h), { kind = "light_set", which = which, fraction = (i - 1) / (CELLS - 1) }),
                x = (i - 1) * cell_w, y = 0,
            }
        end
        local bar = BoardUI.overlay(track_w, row_h, bar_layers)
        local percent = (level.max > level.min) and math.floor(frac * 100 + 0.5) or 0
        local function extreme(name, kind)
            local pill = MenuUI.pill(name, { kind = "outline", w = ext_w - px(4), h = 32, s = 12, pad_x = 2 })
            return BoardUI.hit(hstack({ w = ext_w, h = row_h }, { flex(0), pill, flex(0) }), { kind = kind, which = which })
        end
        rows[#rows + 1] = hstack({ w = iw, h = row_h }, {
            MenuUI.iconButton(icon_name, icon_action, { size = 22 }),
            extreme(_("Min"), "light_min"),
            MenuUI.iconButton("minus", { kind = "light_step", which = which, delta = -1 }, { size = 18, sw = 2.5 }),
            bar,
            MenuUI.iconButton("plus", { kind = "light_step", which = which, delta = 1 }, { size = 18, sw = 2.5 }),
            extreme(_("Max"), "light_max"),
            text(label or (percent .. "%"), { s = 15, b = true, w = value_w, align = "right" }),
        })
    end

    if Device:hasFrontlight() then
        local b = brightness()
        line("sun", { kind = "light_toggle" }, b, "fl", b.cur <= b.min and _("Off") or nil)
    end
    local w = warmth()
    if w then line("thermometer-sun", nil, w, "nl") end
    return rows
end

-- ------------------------------------------------------------ actions
-- One step on the + and - buttons: the smallest the light has (1%, on a 0 to 100 scale).
local function stepOf(_level)
    return 1
end

--- Handles the sheet's actions. Returns true if `action` was one of ours (the caller then redraws).
function Light.handle(action)
    local kind = action and action.kind
    if kind == "light_toggle" then
        local p = powerd()
        p:toggleFrontlight()
        p:updateResumeFrontlightState()
        return true
    end
    if kind == "light_min" or kind == "light_max" then
        local level = action.which == "fl" and brightness() or warmth()
        if not level then return true end
        -- Min on brightness is the dimmest the light goes while on (1%), not off: Off is the sun button, or the left end
        -- of the bar. Warmth has no off, so its Min is its lowest level.
        local lowest = action.which == "fl" and math.min(level.max, level.min + 1) or level.min
        local value = kind == "light_min" and lowest or level.max
        if action.which == "fl" then setBrightness(value) else setWarmth(value) end
        return true
    end
    if kind == "light_set" or kind == "light_step" then
        local level = action.which == "fl" and brightness() or warmth()
        if not level then return true end
        local value
        if kind == "light_set" then
            value = level.min + math.floor(action.fraction * (level.max - level.min) + 0.5)
        else
            value = level.cur + action.delta * stepOf(level)
        end
        value = math.max(level.min, math.min(level.max, value))
        if action.which == "fl" then setBrightness(value) else setWarmth(value) end
        return true
    end
    return false
end

-- ------------------------------------------------------------ dragging
-- Where a bar is on screen, from the tap cells its row made (page.hits): { which =, x =, w =, y =, h = } for the bar
-- under `pos` (a finger's width of slack all round), or nil.
function Light.barAt(page, pos)
    local bars = {}
    for _i, area in ipairs(page.hits or {}) do
        local a, d = area.action, area.dimen
        if a and a.kind == "light_set" and d then
            local bar = bars[a.which]
            if not bar then
                bars[a.which] = { which = a.which, x0 = d.x, x1 = d.x + d.w, y0 = d.y, y1 = d.y + d.h }
            else
                bar.x0, bar.x1 = math.min(bar.x0, d.x), math.max(bar.x1, d.x + d.w)
                bar.y0, bar.y1 = math.min(bar.y0, d.y), math.max(bar.y1, d.y + d.h)
            end
        end
    end
    local slack = require("bookorbit_board_metrics").px(14)
    for _which, bar in pairs(bars) do
        if pos.x >= bar.x0 - slack and pos.x <= bar.x1 + slack and pos.y >= bar.y0 - slack and pos.y <= bar.y1 + slack then
            return { which = bar.which, x = bar.x0, w = bar.x1 - bar.x0 }
        end
    end
    return nil
end

local REDRAW_EVERY = 0.12    -- seconds: the screen follows the finger at e-ink pace; the level itself follows at once

--- A finger moving over a bar: sets that level to where it is. Returns true if it took the gesture.
function Light.pan(page, ges)
    if not (ges and ges.pos) then return false end
    local drag = page._light_drag
    if not drag then
        local bar = Light.barAt(page, ges.pos)
        if not bar then return false end
        drag = { which = bar.which, x = bar.x, w = math.max(1, bar.w), last = 0 }
        page._light_drag = drag
    end
    local fraction = math.min(1, math.max(0, (ges.pos.x - drag.x) / drag.w))
    Light.handle({ kind = "light_set", which = drag.which, fraction = fraction })
    local now = require("socket").gettime()
    if drag.flush then UIManager:unschedule(drag.flush) end
    if now - drag.last >= REDRAW_EVERY then
        drag.last = now
        page:refresh("fast")
    else
        drag.flush = function() drag.last = require("socket").gettime(); page:refresh("fast") end
        UIManager:scheduleIn(REDRAW_EVERY, drag.flush)
    end
    return true
end

--- The finger lifted: one clean redraw at the final level.
function Light.panRelease(page)
    local drag = page._light_drag
    if not drag then return false end
    if drag.flush then UIManager:unschedule(drag.flush) end
    page._light_drag = nil
    page:refresh("ui")
    return true
end

--- Makes a MenuPage class (the sheet, the reading panel) follow a finger dragged along a bar.
function Light.enableDrag(Class)
    local base_init = Class.init
    function Class:init()
        base_init(self)
        local GestureRange = require("ui/gesturerange")
        self.ges_events.PanLight = { GestureRange:new{ ges = "pan", range = self.dimen } }
        self.ges_events.PanReleaseLight = { GestureRange:new{ ges = "pan_release", range = self.dimen } }
    end
    function Class:onPanLight(_, ges) return Light.pan(self, ges) end
    function Class:onPanReleaseLight() return Light.panRelease(self) end
end

-- ------------------------------------------------------------ the standalone sheet
local LightPage
local function class()
    if LightPage then return LightPage end
    local MenuPage = require("bookorbit_menu_page")
    LightPage = MenuPage:extend{ name = "enhancer_light", covers_fullscreen = false }
    Light.enableDrag(LightPage)
    function LightPage:paintTo(bb, x, y) self[1]:paintTo(bb, x, y) end
    function LightPage:refresh(mode)
        self:rebuild()
        UIManager:setDirty("all", function() return mode or "ui", self.dimen end)
    end
    function LightPage:onSuspend() self:close() end
    function LightPage:onSetDimensions() self:close() end
    return LightPage
end

local function build(page, sw, sh)
    local BoardUI = require("bookorbit_board_ui")
    local BoardMetrics = require("bookorbit_board_metrics")
    local MenuUI = require("bookorbit_menu_ui")
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local mx = MenuUI.mx()
    local iw = sw - 2 * mx
    local rows = Light.rows(iw)
    local items = {}
    for _i, row in ipairs(rows) do
        if #items > 0 then items[#items + 1] = BoardUI.space(nil, px(4)) end
        items[#items + 1] = row
    end
    local body = BoardUI.vstack({ w = iw }, items)
    local hair = math.max(1, px(1.5))
    local h = px(8) + body:getSize().h + px(12)
    local y = sh - h
    page.panel_rect = Geom:new{ x = 0, y = y, w = sw, h = h }
    return BoardUI.overlay(sw, sh, {
        { widget = BoardUI.hit(BoardUI.space(sw, math.max(1, y)), { kind = "close" }), x = 0, y = 0 },
        { widget = BoardUI.rect(sw, h, INK.white), x = 0, y = y },
        { widget = BoardUI.vstack({ w = sw, pad = { px(8), mx, px(12), mx } }, { body }), x = 0, y = y },
        { widget = BoardUI.rect(sw, hair, INK.black), x = 0, y = y },
    })
end

local current

--- Opens the sheet over whatever is showing (the reader, the home page).
function Light.close()
    if current and not current.closed then current:close() end
end

function Light.open()
    if current and not current.closed then return true end
    -- The reading panel is up: its own sheet changes to the light, instead of this one piling on top.
    local ok_panel, Panel = pcall(require, "enhancer_reader_panel")
    if ok_panel and Panel.isOpen() then
        Panel.current.view = "light"
        Panel.current:refresh()
        return true
    end
    local ok, MenuPage = pcall(require, "bookorbit_menu_page")
    if not ok or not MenuPage then return false end
    local fine, page = pcall(function()
        return class():new{
            build = build,
            on_action = function(pg, action)
                if Light.handle(action) then pg:refresh() end
            end,
            on_close = function()
                current = nil
                UIManager:setDirty("all", "ui")
            end,
        }
    end)
    if not fine or not page then
        logger.err("[enhancer] light sheet: couldn't build:", page)
        return false
    end
    current = page
    UIManager:show(page, "ui")
    return true
end

--- Makes Device:showLightDialog (the Light gesture, tiles that call it) open the sheet.
function Light.install()
    if Light.installed then return true end
    if type(Device.showLightDialog) ~= "function" or not Device:hasFrontlight() then return false end
    local stock = Device.showLightDialog
    Device.showLightDialog = function(self, ...)
        if not require("enhancer_features").on("feat_light") then return stock(self, ...) end
        local ok, opened = pcall(Light.open)
        if ok and opened then return end
        if not ok then logger.err("[enhancer] light sheet failed, using the stock dialog:", opened) end
        return stock(self, ...)
    end
    Light.installed = true
    logger.info("[enhancer] light sheet installed")
    return true
end

return Light
