--[[--
Modular home pages: add, delete, rename and reorder the board's pages from its
edit mode (Pages button). Spec: docs/spec/home-pages.md.

BookOrbit's saved board is already a list of { id, items } pages; what is
fixed is the code reading it (BoardStore.PAGE_COUNT = 4, fixed ids and names).
Every reader takes BoardStore.PAGE_COUNT at call time, so we drive it from the
real page count instead.
--]]
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Ops = require("enhancer_page_ops")
local _ = require("gettext")
local T = require("ffi/util").template

local Pages = { installed = false }

local KEY = "bookorbit_enhancer"
local STOCK_COUNT = 4

-- ------------------------------------------------------------- our settings
local function store()
    local s = G_reader_settings:readSetting(KEY)
    if not s then
        s = {}
        G_reader_settings:saveSetting(KEY, s)
    end
    return s
end

local function names()
    local s = store()
    s.board_page_names = s.board_page_names or {}
    return s.board_page_names
end

local function nextId(pages)
    local s = store()
    local id, counter = Ops.newId(pages, names(), s.board_page_counter or 0)
    s.board_page_counter = counter
    return id, counter
end

local function wrap(class, name, make)
    local orig = class[name]
    if type(orig) ~= "function" then
        logger.warn("[enhancer] pages:", name, "not found, skipping")
        return false
    end
    class[name] = make(orig)
    return true
end

local function copyItem(it)
    local props
    if it.props then
        props = {}
        for k, v in pairs(it.props) do props[k] = v end
    end
    return { type = it.type, cw = it.cw, rh = it.rh, chrome = it.chrome, props = props }
end

-- ------------------------------------------------------------- BoardStore
local function installStore(BoardStore)
    for _i, field in ipairs({ "pageName", "pageNames", "pages", "withCustomPages", "withPreset", "read",
            "layoutKey", "starterPages", "PAGE_IDS" }) do
        if BoardStore[field] == nil then
            logger.warn("[enhancer] pages: BoardStore." .. field .. " not found, home pages off")
            return nil
        end
    end
    local BUILTIN = {}
    for _i, id in ipairs(BoardStore.PAGE_IDS) do BUILTIN[id] = true end
    local orig_pageName = BoardStore.pageName
    local orig_pageNames = BoardStore.pageNames
    local orig_pages = BoardStore.pages
    local orig_withCustomPages = BoardStore.withCustomPages
    local orig_withPreset = BoardStore.withPreset

    -- These run on every board draw: any error logs and BookOrbit's own runs.
    local function guarded(name, orig, fn)
        return function(...)
            local r = { pcall(fn, ...) }
            if r[1] then return unpack(r, 2, table.maxn(r)) end
            logger.err("[enhancer] pages:", name, "failed, using BookOrbit's own:", r[2])
            return orig(...)
        end
    end

    -- Our name first, then BookOrbit's for its own pages. BookOrbit's lookup
    -- answers "Home" for any id it doesn't know, which would label every page
    -- we add.
    BoardStore.pageName = guarded("pageName", orig_pageName, function(id)
        local own = names()[id]
        if own then return own end
        if BUILTIN[id] then return orig_pageName(id) end
        return _("Page")
    end)

    BoardStore.pageNames = guarded("pageNames", orig_pageNames, function(pages)
        local out = {}
        local n = pages and #pages or #BoardStore.PAGE_IDS
        for index = 1, n do
            local page = pages and pages[index]
            out[index] = BoardStore.pageName(page and page.id or BoardStore.PAGE_IDS[index])
        end
        return out
    end)

    -- Stock behaviour for a board we haven't saved; ours keeps every page and
    -- the ids as saved. A board saved by stock BookOrbit has no `ep` mark, so
    -- the four fixed slots (and the Decor page a pre-Decor board lacks) apply
    -- as before. Once saved by us, a deleted Decor page stays deleted.
    BoardStore.pages = guarded("pages", orig_pages, function(settings, cols, has_light, landscape)
        local state = BoardStore.read(settings)
        local custom = state.custom[BoardStore.layoutKey(cols, landscape)]
        if not (type(custom) == "table" and type(custom.pages) == "table" and #custom.pages > 0) then
            return orig_pages(settings, cols, has_light, landscape)
        end
        local marked = custom.ep == 1
        local count = marked and #custom.pages or STOCK_COUNT
        local pages, starter = {}, nil
        for index = 1, count do
            local page = custom.pages[index]
            if page == nil and not marked and BoardStore.PAGE_IDS[index] == "decor" then
                starter = starter or BoardStore.starterPages(cols, state.preset, has_light, landscape)
                page = { id = starter[index].id, items = starter[index].base }
            end
            local items = {}
            if type(page) == "table" and type(page.items) == "table" then
                for _i, it in ipairs(page.items) do
                    if type(it) == "table" and it.type == "shelf" and (tonumber(it.rh) or 1) < 2 then
                        it = copyItem(it)
                        it.rh = 2
                    end
                    table.insert(items, it)
                end
            end
            local id = type(page) == "table" and type(page.id) == "string" and page.id ~= ""
                and (marked or BUILTIN[page.id]) and page.id or BoardStore.PAGE_IDS[index] or ("p" .. index)
            pages[index] = { id = id, base = items, extras = {} }
        end
        return pages, true
    end)

    function BoardStore.withCustomPages(settings, cols, pages, landscape)
        local state = orig_withCustomPages(settings, cols, pages, landscape)
        pcall(function()
            local entry = state.custom[BoardStore.layoutKey(cols, landscape)]
            if entry then entry.ep = 1 end
        end)
        return state
    end

    -- Every "start over" (first-run pick, Settings › Home layout, Reset Home,
    -- Reset all pages) builds its result here and persists it, so the names of
    -- pages that are about to go go with it.
    function BoardStore.withPreset(settings, preset)
        pcall(function()
            store().board_page_names = nil
            G_reader_settings:flush()
        end)
        return orig_withPreset(settings, preset)
    end
    return BUILTIN
end

-- ------------------------------------------------------------- page count
local function installCount(Catalog, BoardStore, BoardLayout, BoardMetrics)
    local function sync(self)
        pcall(function()
            if self.board_edit and self.board_edit.pages then
                BoardStore.PAGE_COUNT = #self.board_edit.pages
                return
            end
            local cols = (self._board_geometry and self._board_geometry.cols)
                or BoardLayout.columnsFor(BoardMetrics.layoutW())
            local custom = BoardStore.read(self.settings).custom[BoardStore.layoutKey(cols, self:boardLandscape())]
            local count = STOCK_COUNT
            if type(custom) == "table" and type(custom.pages) == "table" and #custom.pages > 0 and custom.ep == 1 then
                count = #custom.pages
            end
            BoardStore.PAGE_COUNT = count
        end)
    end
    Pages.sync = sync

    for _i, name in ipairs({ "boardPage", "boardPages", "boardPageNames", "boardFooter", "boardFlip", "boardEditRun",
            "boardEnterEdit", "boardEditablePages", "boardExitEdit" }) do
        wrap(Catalog, name, function(orig)
            return function(self, ...)
                sync(self)
                local r = { orig(self, ...) }
                sync(self)
                return unpack(r, 1, table.maxn(r))
            end
        end)
    end

    -- The first-run layout picker shows the four starter pages.
    wrap(Catalog, "boardBuildStarter", function(orig)
        return function(self, ...)
            BoardStore.PAGE_COUNT = STOCK_COUNT
            local r = { orig(self, ...) }
            sync(self)
            return unpack(r, 1, table.maxn(r))
        end
    end)
end

-- ------------------------------------------------------------- editing
local function afterEdit(self, edit, show_index)
    edit.changed = true
    edit.selected = nil
    local BoardStore = require("bookorbit_board_store")
    BoardStore.PAGE_COUNT = #edit.pages
    if self.current_context then
        self.current_context.board_page = math.max(1, math.min(#edit.pages, show_index))
    end
    self:updateItems(nil, true)
end

local function toast(text)
    require("bookorbit_toast").error(text)
end

local function starterFor(self, id)
    local BoardStore = require("bookorbit_board_store")
    local BoardMetrics = require("bookorbit_board_metrics")
    local g = self:boardGeometry()
    local m = BoardMetrics.get()
    local state = BoardStore.read(self.settings)
    for _i, page in ipairs(BoardStore.starterPages(g.cols, state.preset, self:boardHasLight(), m.w > m.h)) do
        if page.id == id then return page, g end
    end
    return nil, g
end

-- Starter widgets fitted to this screen; what doesn't fit is kept aside as hidden.
local function fittedItems(self, id)
    local BoardLayout = require("bookorbit_board_layout")
    local starter, g = starterFor(self, id)
    local items, hidden = {}, {}
    if starter then
        local packed = BoardLayout.fitPage(g, starter.base, starter.extras)
        for _i, it in ipairs(packed.placed) do table.insert(items, copyItem(it)) end
        for _i, it in ipairs(packed.dropped) do table.insert(hidden, copyItem(it)) end
    end
    return items, hidden
end

-- Menu actions run from a UI tick, so a failure is shown, not thrown.
local function guard(label, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            logger.err("[enhancer] pages:", label, "failed:", err)
            require("bookorbit_toast").error(_("Couldn't change the pages."))
        end
    end
end

local addPage = guard("add page", function(self, template_id)
    local BoardStore = require("bookorbit_board_store")
    local edit = self.board_edit
    if not edit then return end
    local id = nextId(edit.pages)
    local items, hidden = {}, {}
    local name
    local used = {}
    for _i, p in ipairs(edit.pages) do used[BoardStore.pageName(p.id)] = true end
    if template_id then
        items, hidden = fittedItems(self, template_id)
        -- A second "Home" would be confusing next to the first: "Home 2".
        local base = BoardStore.pageName(template_id)
        name = base
        local n = 1
        while used[name] do
            n = n + 1
            name = base .. " " .. n
        end
    else
        -- "Page 5" for the fifth page, skipping a number some page already has.
        local n = #edit.pages + 1
        repeat
            name = T(_("Page %1"), n)
            n = n + 1
        until not used[name]
    end
    local at, why = Ops.add(edit.pages, { id = id, items = items, hidden = hidden }, self:boardPage())
    if not at then
        return toast(why == "max" and T(_("A board can have up to %1 pages."), Ops.MAX) or _("Couldn't add a page."))
    end
    names()[id] = name
    G_reader_settings:flush()
    afterEdit(self, edit, at)
end)

local deletePage = guard("delete page", function(self)
    local edit = self.board_edit
    if not edit then return end
    local at, why = Ops.delete(edit.pages, self:boardPage())
    if not at then
        return toast(why == "min" and _("A board needs at least one page.") or _("Couldn't delete the page."))
    end
    afterEdit(self, edit, at)
end)

local movePage = guard("move page", function(self, delta)
    local edit = self.board_edit
    if not edit then return end
    local at = Ops.move(edit.pages, self:boardPage(), delta)
    if not at then return end
    afterEdit(self, edit, at)
end)

local renamePage = guard("rename page", function(self)
    local InputDialog = require("ui/widget/inputdialog")
    local BoardStore = require("bookorbit_board_store")
    local edit = self.board_edit
    local page = edit and edit.pages[self:boardPage()]
    if not page then return end
    local dialog
    dialog = InputDialog:new{
        title = _("Rename page"),
        input = BoardStore.pageName(page.id),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = guard("rename page", function()
                local text = dialog:getInputText()
                UIManager:close(dialog)
                Ops.rename(names(), page.id, text)
                G_reader_settings:flush()
                afterEdit(self, edit, self:boardPage())
            end) },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end)

local function showAddMenu(self)
    local DialogUI = require("bookorbit_dialog_ui")
    local BoardStore = require("bookorbit_board_store")
    local rows = {
        { icon = "plus", label = _("Blank page"), sub = _("Start empty, add your own widgets"), run = function() addPage(self, nil) end },
    }
    for _i, id in ipairs(BoardStore.PAGE_IDS) do
        table.insert(rows, { icon = "layout-grid", label = T(_("Based on %1"), BoardStore.pageName(id)),
            sub = _("Starts with that page's widgets"), run = function() addPage(self, id) end })
    end
    DialogUI.actions{ title = _("Add a page"), sub = _("It goes right after this one"), rows = rows }
end

local function showPagesMenu(self)
    local DialogUI = require("bookorbit_dialog_ui")
    local edit = self.board_edit
    if not edit then return end
    local page, count = self:boardPage(), #edit.pages
    DialogUI.actions{
        title = _("Pages"),
        sub = T(_("%1 of %2 pages"), page, count),
        rows = {
            { icon = "plus", label = _("Add a page"), opens = true, disabled = count >= Ops.MAX,
                sub = count >= Ops.MAX and T(_("Up to %1 pages"), Ops.MAX) or nil,
                run = function() showAddMenu(self) end },
            { icon = "pen-line", label = _("Rename this page"), run = function() renamePage(self) end },
            { icon = "chevron-left", label = _("Move earlier"), disabled = page <= 1,
                sub = page <= 1 and _("This is the first page") or nil, run = function() movePage(self, -1) end },
            { icon = "chevron-right", label = _("Move later"), disabled = page >= count,
                sub = page >= count and _("This is the last page") or nil, run = function() movePage(self, 1) end },
            { icon = "trash", label = _("Delete this page"), disabled = count <= 1,
                sub = count <= 1 and _("A board needs at least one page") or _("Its widgets are removed"),
                run = function()
                    DialogUI.confirm{
                        title = _("Delete this page?"),
                        text = _("Its widgets are removed. Other pages stay as they are."),
                        ok_label = _("Delete"),
                        on_ok = function() deletePage(self) end,
                    }
                end },
            { icon = "rotate-ccw", label = _("Reset this page"), sub = _("Back to how it started"), run = function()
                self:boardResetPage(self:boardPage())
            end },
            { icon = "rotate-ccw", label = _("Reset all pages"), sub = _("Back to the four starting pages"), run = function()
                DialogUI.confirm{
                    title = _("Reset all pages?"),
                    text = _("Every page goes back to its starting layout, and added pages are removed."),
                    ok_label = _("Reset"),
                    on_ok = function() self:boardResetAll() end,
                }
            end },
        },
    }
end

local function installEdit(Catalog, BUILTIN, BoardStore)
    wrap(Catalog, "boardShowPagesMenu", function(orig)
        return function(self, ...)
            local ok, err = pcall(showPagesMenu, self)
            if ok then return end
            logger.err("[enhancer] pages: menu failed, using BookOrbit's:", err)
            return orig(self, ...)
        end
    end)

    -- By page id, not position: positions change when pages are moved.
    wrap(Catalog, "boardResetPage", function(orig)
        return function(self, page, ...)
            local edit = self.board_edit
            local target = edit and edit.pages[page]
            if not target then return orig(self, page, ...) end
            local ok, err = pcall(function()
                if BUILTIN[target.id] then
                    local items = fittedItems(self, target.id)
                    target.items = items
                else
                    target.items, target.hidden = {}, {}
                end
                edit.selected = nil
                edit.changed = true
                self:updateItems(nil, true)
            end)
            if not ok then
                logger.err("[enhancer] pages: reset failed, using BookOrbit's:", err)
                return orig(self, page, ...)
            end
        end
    end)

    -- Forget names of pages that are gone.
    wrap(Catalog, "boardSavePages", function(orig)
        return function(self, g, pages, ...)
            local r = { orig(self, g, pages, ...) }
            pcall(function()
                -- Keep names for pages on any screen layout, not only this one.
                local alive = {}
                for _k, entry in pairs(BoardStore.read(self.settings).custom) do
                    for _i, p in ipairs(type(entry) == "table" and entry.pages or {}) do table.insert(alive, p) end
                end
                store().board_page_names = Ops.prune(names(), alive)
                G_reader_settings:flush()
            end)
            return unpack(r, 1, table.maxn(r))
        end
    end)

    -- The one-time import of the old four-slot dashboard indexes pages 1 to 3.
    wrap(Catalog, "boardMigrateLegacyShelves", function(orig)
        return function(self, ...)
            local ok, result = pcall(orig, self, ...)
            if ok then return result end
            logger.warn("[enhancer] pages: legacy shelf import skipped:", result)
            return false
        end
    end)
end

function Pages.install(Catalog)
    if Pages.installed then return true end
    local BoardStore = require("bookorbit_board_store")
    local BoardLayout = require("bookorbit_board_layout")
    local BoardMetrics = require("bookorbit_board_metrics")
    local BUILTIN = installStore(BoardStore)
    if not BUILTIN then return false end
    installCount(Catalog, BoardStore, BoardLayout, BoardMetrics)
    installEdit(Catalog, BUILTIN, BoardStore)
    Pages.installed = true
    logger.info("[enhancer] pages: modular home pages installed")
    return true
end

return Pages
