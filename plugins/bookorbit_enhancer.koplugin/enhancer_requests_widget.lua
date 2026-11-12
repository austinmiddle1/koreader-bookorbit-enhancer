--[[--
The Home widget for book requests (Customize > Add widget > Library > Book requests). Shows what is waiting
(requests ready to read, requests still open, the latest one's status) and opens the requests pages on a tap.
Spec: docs/spec/book-requests.md.

BookOrbit's board draws each widget type from a table of builders (BoardWidgets.W) and offers the types in
BoardEdit.LIBRARY; we add one entry to each, and handle the tap kind ourselves by wrapping Catalog:boardRun.
Drawing never touches the network: it reads a small cache (counts and the latest request) that the background
sync refreshes (Widget.refresh), and that the requests pages update when they load.
--]]
local Api = require("enhancer_requests_api")
local Config = require("enhancer_config")
local Plan = require("enhancer_requests_plan")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Widget = { installed = false }

local KIND = "enh_requests"

-- ---------------------------------------------------------------- the cache
local function server_of(client) return tostring(client and client.server_url) end

local function store()
    local s = Config.store(G_reader_settings)
    s.requests_cache = type(s.requests_cache) == "table" and s.requests_cache or {}
    s.requests_seen = type(s.requests_seen) == "table" and s.requests_seen or {}
    return s
end

--- What the tile shows for this server: { open =, ready =, latest = { title =, status =, percent = } } or nil.
function Widget.state(client)
    local rec = store().requests_cache[server_of(client)]
    return type(rec) == "table" and rec or nil
end

-- Folds a list of the person's requests (newest first) into the cache. "Ready" = available and not yet seen on the
-- My requests page.
local function fold(client, items, open_count)
    local s = store()
    local server = server_of(client)
    local seen = type(s.requests_seen[server]) == "table" and s.requests_seen[server] or {}
    local ready, open = 0, 0
    for _i, item in ipairs(items) do
        if item.status == "available" and not seen[tostring(item.id)] then ready = ready + 1 end
        if Plan.isOpen(item.status) then open = open + 1 end
    end
    local latest = items[1]
    local download = latest and type(latest.download) == "table" and latest.download or nil
    s.requests_cache[server] = {
        open = tonumber(open_count) or open, ready = ready,
        latest = latest and { title = latest.title, status = latest.status, percent = download and download.progressPercent } or nil,
        at = os.time(),
    }
    pcall(function() G_reader_settings:flush() end)
end

--- Marks every available request in `items` as seen (the My requests page showed them).
function Widget.markSeen(client, items)
    local s = store()
    local server = server_of(client)
    s.requests_seen[server] = type(s.requests_seen[server]) == "table" and s.requests_seen[server] or {}
    for _i, item in ipairs(items) do
        if item.status == "available" then s.requests_seen[server][tostring(item.id)] = true end
    end
    fold(client, items)
end

--- Updates the cache from what a requests page already loaded.
function Widget.note(client, items) fold(client, items) end

--- Refreshes the cache from the server (a Trapper context; silent). Returns true if it changed.
function Widget.refresh(client)
    if not Api.signedIn(client) then
        store().requests_cache[server_of(client)] = nil
        return false
    end
    local body = Api.get(client, "/book-requests", { limit = 20, sortBy = "createdAt", sortDir = "desc" })
    if type(body) ~= "table" or type(body.items) ~= "table" then return false end
    local summary = Api.get(client, "/book-requests/summary")
    fold(client, body.items, type(summary) == "table" and summary.mine or nil)
    return true
end

--- Draws Home again if it is what's showing (after the cache changed).
function Widget.redraw(catalog)
    pcall(function()
        if catalog and catalog.dashboardMode and catalog:dashboardMode() and catalog.updateItems then catalog:updateItems(nil, true) end
    end)
end

-- ---------------------------------------------------------------- the tile
local function build(ctx, w, hh, catalog)
    local BoardUI, BoardMetrics = require("bookorbit_board_ui"), require("bookorbit_board_metrics")
    local BoardColour = require("bookorbit_board_colour")
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local text, vstack, hstack, space, flex, icon = BoardUI.text, BoardUI.vstack, BoardUI.hstack, BoardUI.space, BoardUI.flex, BoardUI.icon
    -- The board is sometimes drawn while no catalog is at hand (just after a book closes): the last client seen stands in,
    -- so a signed-in tile doesn't flash "Ask for a book".
    local client = (catalog and catalog.client) or Widget.last_client
    if client then Widget.last_client = client end
    local signed_in = client and Api.signedIn(client)
    local state = signed_in and Widget.state(client) or nil
    local pad = px(12)
    local iw = w - 2 * pad

    -- What the tile says: a big line, and a small one under it.
    local title, line
    if not signed_in then
        title, line = _("Ask for a book"), _("Sign in to start")
    elseif not state then
        title, line = _("Your requests"), _("Tap to load them")
    elseif state.ready > 0 then
        title = state.ready == 1 and _("1 ready") or T(_("%1 ready"), state.ready)
    elseif state.open > 0 then
        title = T(_("%1 open"), state.open)
    else
        title = _("None open")
    end
    if signed_in and state and state.latest then
        line = (state.latest.title or "?") .. " · " .. Plan.statusLabel(state.latest.status, state.latest.percent)
    elseif signed_in and state then
        line = _("Nothing requested yet")
    end

    local function head()
        local right = icon("book-heart", px(17), BoardColour.icon(ctx, 2.25))
        return BoardUI.spread(iw, text(_("Requests"), { s = 13, b = true }), right, BoardMetrics.lh1(13))
    end
    local function action_row()
        return hstack({ gap = px(5) }, { icon("plus", px(14), BoardColour.icon(ctx, 2.5)), text(_("Request a book"), { s = 12, b = true }) })
    end
    local function big(size) return text(title, { s = size, b = true, w = iw }) end
    local function small(size, lines) return text(line or "", { s = size, col = INK.g4, w = iw, lines = lines }) end

    local variants = {
        function()
            return vstack({ w = w, h = hh, pad = pad }, { head(), flex(0), big(22), space(nil, px(2)), small(12, 2), space(nil, px(6)), action_row() })
        end,
        function()
            return vstack({ w = w, h = hh, pad = pad }, { head(), flex(0), big(20), space(nil, px(2)), small(12, 1), space(nil, px(6)), action_row() })
        end,
        function()
            return vstack({ w = w, h = hh, pad = pad }, { head(), flex(0), big(18), space(nil, px(2)), small(12, 1) })
        end,
        function()
            return vstack({ w = w, h = hh, pad = pad }, { head(), flex(0), big(16) })
        end,
    }
    return BoardUI.pick(variants)
end

-- ---------------------------------------------------------------- install
local function entry()
    return { type = "requests", name = function() return _("Book requests") end,
        desc = function() return _("Ask for books; see what is ready") end, sizes = { "M", "S", "L" }, tab = "library" }
end

function Widget.install()
    if Widget.installed then return true end
    local ok_w, BoardWidgets = pcall(require, "bookorbit_board_widgets")
    local ok_e, BoardEdit = pcall(require, "bookorbit_board_edit")
    local ok_c, Catalog = pcall(require, "bookorbit_catalog")
    if not (ok_w and ok_e and ok_c) or type(BoardWidgets.W) ~= "table" or type(BoardEdit.LIBRARY) ~= "table" or type(Catalog.boardRun) ~= "function" then
        logger.warn("[enhancer] requests widget: BookOrbit's board code not found, no widget")
        return false
    end

    -- The widget itself. The board passes the catalog through ctx.catalog when it has it; otherwise the open catalog.
    local function openCatalog(ctx)
        if ctx and ctx.catalog then return ctx.catalog end
        local wifisync = require("enhancer_wifisync")
        local bo = wifisync.ui and wifisync.ui.bookorbit
        return bo and bo.catalog_browser
    end
    BoardWidgets.W.requests = function(ctx, w, hh)
        local catalog = openCatalog(ctx)
        local BoardUI = require("bookorbit_board_ui")
        return BoardUI.hit(build(ctx, w, hh, catalog), { kind = KIND })
    end
    if type(BoardWidgets.SIG) == "table" then
        BoardWidgets.SIG.requests = function(ctx)
            local catalog = openCatalog(ctx)
            local client = catalog and catalog.client
            local state = client and Api.signedIn(client) and Widget.state(client)
            if not client then return "none" end
            if not Api.signedIn(client) then return "out" end
            if not state then return "in" end
            return table.concat({ state.open or 0, state.ready or 0, state.latest and state.latest.status or "-", state.latest and state.latest.percent or "-",
                state.latest and state.latest.title or "-" }, "|")
        end
    end

    -- Offered in Customize > Add widget.
    local present = false
    for _i, item in ipairs(BoardEdit.LIBRARY) do
        if item.type == "requests" then present = true end
    end
    if not present then table.insert(BoardEdit.LIBRARY, entry()) end

    -- Its tap.
    local orig = Catalog.boardRun
    Catalog.boardRun = function(self, action, tile)
        if type(action) == "table" and action.kind == KIND then
            local fine, err = pcall(function()
                if not require("enhancer_features").on("feat_requests") then return end
                require("enhancer_requests_page").open(self._manager, self, nil)
            end)
            if not fine then logger.err("[enhancer] requests widget: tap failed:", err) end
            return
        end
        return orig(self, action, tile)
    end

    Widget.installed = true
    logger.info("[enhancer] requests widget installed")
    return true
end

return Widget
