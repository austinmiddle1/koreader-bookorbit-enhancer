--[[--
The book-request screens (spec: docs/spec/book-requests.md): a home page (sign in, request a book, my requests,
sign out), the list of your requests, and search results to request from. Built like BookOrbit's own settings
pages (MenuPage, MenuUI); the pure parts are in enhancer_requests_plan.lua, the network in enhancer_requests_api.lua.
--]]
local Api = require("enhancer_requests_api")
local Config = require("enhancer_config")
local Widget = require("enhancer_requests_widget")
local NetworkMgr = require("ui/network/manager")
local Plan = require("enhancer_requests_plan")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Pages = {}

local PER_PAGE = 6

-- The pages opened from the settings page (and the settings page itself), so opening a book can close them all and
-- land on the book, not on the settings page it was reached from.
local open_pages, opener = {}, nil

local function closeAll()
    for _i, page in ipairs(open_pages) do
        if not page.closed then pcall(page.close, page) end
    end
    open_pages = {}
    if opener and not opener.closed then pcall(opener.close, opener) end
    opener = nil
end

local function openBook(catalog, book_id)
    closeAll()
    UIManager:nextTick(function() catalog:loadBookDetail(book_id) end)
end

-- Runs fn in a Trapper coroutine without a loading pill (the screen stays as it is); skipped without Wi-Fi.
local function quiet(fn)
    if not NetworkMgr:isConnected() then return end
    require("ui/trapper"):wrap(function()
        local ok, err = pcall(fn)
        if not ok then logger.err("[enhancer] requests:", err) end
    end)
end


local function toast() return require("bookorbit_toast") end

-- ---------------------------------------------------------------- a paged list page
-- spec: name, title, sub (string or function), entries() -> list, row(entry, iw, index) -> MenuUI row, head(iw) ->
-- rows shown above the list (not paged), foot(iw) -> rows below it, on_action(page, action) for taps.
local function listPage(plugin, catalog, spec)
    local MenuUI, BoardUI, BoardMetrics = require("bookorbit_menu_ui"), require("bookorbit_board_ui"), require("bookorbit_board_metrics")
    local MenuPage = require("bookorbit_menu_page")
    local Geom = require("ui/geometry")
    local px = BoardMetrics.px
    local offset = 0
    local per = PER_PAGE  -- rows to a page: fewer when the screen is short (the Clara Colour is 120 dp shorter than the Libra Colour)

    local function build(page, sw, sh)
        local mx = MenuUI.mx()
        local w = sw - 2 * mx
        local iw = MenuUI.rowsIn(w)
        local list = spec.entries and spec.entries() or {}

        -- The whole page for n rows of the list; the caller keeps the largest n whose page fits the screen.
        local function assemble(n, height)
            local at = math.floor(offset / n) * n
            local items = {
                MenuUI.pageHeader(w, spec.title, { sub = type(spec.sub) == "function" and spec.sub(#list) or spec.sub }),
                BoardUI.space(nil, px(8)),
            }
            local function group(rows)
                local kept = {}
                for _i, row in ipairs(rows or {}) do
                    if row then kept[#kept + 1] = row end
                end
                if #kept > 0 then
                    items[#items + 1] = MenuUI.group(w, kept)
                    items[#items + 1] = BoardUI.space(nil, px(12))
                end
            end
            if spec.head then group(spec.head(iw)) end
            local rows = {}
            for i = at + 1, math.min(#list, at + n) do rows[#rows + 1] = spec.row(list[i], iw, i) end
            group(rows)
            if #list > n then
                group({
                    MenuUI.row(iw, { icon = "chevron-left", label = _("Previous"), action = at > 0 and { kind = "enh_rpage", delta = -1 } or nil }),
                    MenuUI.row(iw, { icon = "chevron-right", label = T(_("Next · page %1 of %2"), math.floor(at / n) + 1, math.ceil(#list / n)),
                        action = at + n < #list and { kind = "enh_rpage", delta = 1 } or nil }),
                })
            end
            if spec.foot then group(spec.foot(iw)) end
            return BoardUI.vstack({ w = sw, h = height, pad = { px(6), mx, px(12), mx } }, items), at
        end

        local count = PER_PAGE
        while count > 2 do
            local natural = assemble(count)
            if natural:getSize().h <= sh then break end
            count = count - 1
        end
        per = count
        if offset >= #list then offset = math.max(0, math.floor((#list - 1) / per) * per) end
        local stack, at = assemble(per, sh)
        offset = at
        page.panel_rect = Geom:new{ x = 0, y = 0, w = sw, h = sh }
        return stack
    end

    local page = MenuPage:new{
        name = spec.name,
        build = build,
        on_action = function(pg, action)
            if type(action) ~= "table" then return true end
            local ok, err = pcall(function()
                if action.kind == "enh_rpage" then
                    offset = math.max(0, offset + action.delta * per)
                    pg:refresh()
                    if spec.prepare then
                        local list = spec.entries()
                        local slice = {}
                        for i = offset + 1, math.min(#list, offset + per) do slice[#slice + 1] = list[i] end
                        quiet(function() if spec.prepare(slice) then pg:refresh() end end)
                    end
                elseif spec.on_action then
                    spec.on_action(pg, action)
                end
            end)
            if not ok then logger.err("[enhancer] requests page action failed:", err) end
            return true
        end,
        plugin = plugin,
        catalog = catalog,
        gestures_data = plugin and plugin.gesturesData and plugin:gesturesData() or nil,
    }
    open_pages[#open_pages + 1] = page
    UIManager:show(page, "ui")
    return page
end

-- ---------------------------------------------------------------- helpers
-- Runs fn in a Trapper coroutine (network calls need one), behind a loading pill. Needs Wi-Fi: nothing here connects.
local function online(label, fn)
    if not NetworkMgr:isConnected() then
        toast().show(_("Needs Wi-Fi. Turn it on, then try again."), { icon = "cloud-off" })
        return
    end
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local pill = toast().loading(label)
        local ok, err = pcall(fn)
        if pill and pill.close then pcall(pill.close, pill) end
        if not ok then
            logger.err("[enhancer] requests:", err)
            toast().error(_("Something went wrong."))
        end
    end)
end

local function ask(title, text, input, password, ok_label, on_ok)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = title, description = text, input = input or "", text_type = password and "password" or nil,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = ok_label, is_enter_default = true, callback = function()
                local value = dialog:getInputText()
                UIManager:close(dialog)
                on_ok(value)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function clientOf(catalog) return catalog and catalog.client end

-- A row with the book's cover on the left (a placeholder with the title until the cover has been fetched), the
-- title and a line under it, and a small icon on the right. o: title, sub, icon, url, action.
local function coverRow(iw, o)
    local BoardUI, BoardMetrics = require("bookorbit_board_ui"), require("bookorbit_board_metrics")
    local INK, px = BoardMetrics.INK, BoardMetrics.px
    local cw, ch = px(46), px(69)
    local cover = BoardUI.cover({ title = o.title }, cw, ch, { path = Api.coverFile(o.url), border = math.max(1, px(0.75)),
        border_col = INK.gb, crop_tol = 0.3, plate = true })
    local glyph = BoardUI.icon(o.icon or "info", px(22), { sw = 2 })
    local text_w = iw - cw - px(14) - px(22) - px(14)
    local column = BoardUI.vstack({ w = text_w }, {
        BoardUI.text(o.title or "?", { s = 16, w = text_w, lines = 2, data = true }),
        o.sub and o.sub ~= "" and BoardUI.text(o.sub, { s = 13, col = INK.g4, w = text_w, lines = 2, data = true }) or false,
    })
    local h = math.max(px(86), column:getSize().h + px(16))
    local row = BoardUI.hstack({ w = iw, h = h, gap = px(14), valign = "center" }, { cover, column, BoardUI.flex(0), glyph })
    local out = o.action and BoardUI.hit(row, o.action) or row
    out._no_icon = true
    return out
end

-- ---------------------------------------------------------------- my requests
function Pages.openMine(plugin, catalog, parent)
    local client = clientOf(catalog)
    local MenuUI = require("bookorbit_menu_ui")
    local items = {}
    local loaded = false
    local page

    local function load()
        online(_("Loading your requests…"), function()
            local body, err, errbody = Api.get(client, "/book-requests", { limit = 50, sortBy = "createdAt", sortDir = "desc" })
            if not body then
                toast().error(Api.errorText(err, errbody))
                if err == "signed_out" and parent then parent:refresh() end
                return
            end
            items, loaded = {}, true
            for _i, item in ipairs(type(body.items) == "table" and body.items or {}) do items[#items + 1] = item end
            pcall(function() Widget.markSeen(client, items); Widget.redraw(catalog) end)  -- what's ready has now been seen: the Home widget updates
            if page then page:refresh() end
            -- Covers for the first page, then draw again.
            local urls = {}
            for i = 1, math.min(#items, PER_PAGE) do urls[#urls + 1] = items[i].coverUrl end
            if Api.fetchCovers(client, urls) > 0 and page then page:refresh() end
        end)
    end

    local function cancel(pg, item)
        require("bookorbit_dialog_ui").confirm{ title = _("Cancel this request?"), text = item.title or "",
            ok_label = _("Cancel request"), on_ok = function()
                online(_("Cancelling…"), function()
                    local body, err, errbody = Api.call(client, "POST", "/book-requests/" .. tostring(item.id) .. "/cancel")
                    if not body then toast().error(Api.errorText(err, errbody)); return end
                    toast().show(_("Request cancelled"), { icon = "x" })
                    load()
                end)
            end }
    end

    page = listPage(plugin, catalog, {
        name = "enhancer_requests_mine",
        title = _("My requests"),
        sub = function(n) return loaded and (n == 0 and _("Nothing requested yet") or (n == 1 and _("1 request · tap an open one to cancel it") or T(_("%1 requests · tap an open one to cancel it"), n))) or _("Loading…") end,
        entries = function() return items end,
        head = function(iw) return { MenuUI.row(iw, { icon = "refresh-cw", label = _("Refresh"), action = { kind = "enh_reload" } }) } end,
        row = function(item, iw)
            local download = type(item.download) == "table" and item.download or nil
            local label = Plan.statusLabel(item.status, download and download.progressPercent)
            local authors = type(item.authors) == "table" and table.concat(item.authors, ", ", 1, math.min(#item.authors, 2)) or nil
            return coverRow(iw, { title = item.title, sub = authors and authors ~= "" and (authors .. " · " .. label) or label,
                icon = Plan.statusIcon(item.status), url = item.coverUrl, action = { kind = "enh_request_tap", item = item } })
        end,
        prepare = function(slice)
            local urls = {}
            for _i, item in ipairs(slice) do urls[#urls + 1] = item.coverUrl end
            return Api.fetchCovers(client, urls) > 0
        end,
        on_action = function(pg, action)
            if action.kind == "enh_reload" then return load() end
            if action.kind ~= "enh_request_tap" then return end
            local item = action.item
            if Plan.isOpen(item.status) then return cancel(pg, item) end
            if item.status == "available" and item.matchedBookId then return openBook(catalog, item.matchedBookId) end
            local reason = item.statusReason
            toast().show(type(reason) == "string" and reason ~= "" and reason or Plan.statusLabel(item.status), { icon = Plan.statusIcon(item.status) })
        end,
    })
    load()
    return page
end

-- ---------------------------------------------------------------- destination library
-- A request needs somewhere to land. The server's own default for ebooks is used when it has one; otherwise a
-- library you can reach: your only one, or the one you picked (remembered per server, changed from the home page).
local function savedLibrary(client)
    local saved = Config.store(G_reader_settings).request_library
    local rec = type(saved) == "table" and saved[tostring(client.server_url)]
    return type(rec) == "table" and type(rec.id) == "number" and rec or nil
end

local function saveLibrary(client, library)
    local s = Config.store(G_reader_settings)
    s.request_library = type(s.request_library) == "table" and s.request_library or {}
    s.request_library[tostring(client.server_url)] = library and { id = library.id, name = library.name } or nil
    pcall(function() G_reader_settings:flush() end)
end

-- The libraries a book could be requested into: { { id =, name = }, ... }, or nil, err, errbody. Must run in a Trapper context.
local function libraries(client)
    local body, err, errbody = Api.get(client, "/libraries")
    if type(body) ~= "table" then return nil, err, errbody end
    local out = {}
    for _i, library in ipairs(body) do
        if type(library) == "table" and type(library.id) == "number" and library.type ~= "podcasts" then
            out[#out + 1] = { id = library.id, name = tostring(library.name or library.id) }
        end
    end
    return out
end

-- A page to pick a library from; on_pick(library or nil). With `server_default`, a first row clears the choice.
local function pickLibrary(plugin, catalog, list, server_default, on_pick)
    local MenuUI = require("bookorbit_menu_ui")
    listPage(plugin, catalog, {
        name = "enhancer_requests_library",
        title = _("Destination library"),
        sub = _("Where requested books are added"),
        entries = function() return list end,
        head = function(iw)
            if not server_default then return {} end
            return { MenuUI.row(iw, { icon = "sliders-horizontal", label = _("Use the server's default"), sub = _("If it has none, you're asked"),
                sublines = 2, action = { kind = "enh_pick_default" } }) }
        end,
        row = function(library, iw, index)
            return MenuUI.row(iw, { icon = "library", label = library.name, action = { kind = "enh_pick", index = index } })
        end,
        on_action = function(pg, action)
            if action.kind == "enh_pick_default" then pg:close(); return on_pick(nil) end
            if action.kind == "enh_pick" then pg:close(); return on_pick(list[action.index]) end
        end,
    })
end

-- ---------------------------------------------------------------- search and request
-- The POST, inside a Trapper context. library: where to put it, or nil to leave it to the server's default.
local function post(catalog, candidate, library, on_done)
    local client = clientOf(catalog)
    local payload = Plan.payload(candidate, "ebook")
    if library then payload.targetLibraryId = library.id end
    local body, err, errbody = Api.call(client, "POST", "/book-requests", payload)
    if not body then toast().error(Api.errorText(err, errbody)); return end
    toast().show(body.subscribed and _("Already requested. You'll get it too.") or _("Requested. BookOrbit is looking for it."), { icon = "check" })
    pcall(function() Widget.refresh(client); Widget.redraw(catalog) end)
    if on_done then on_done() end
end

local function submit(plugin, catalog, candidate, on_done)
    local client = clientOf(catalog)
    online(_("Requesting…"), function()
        local library = savedLibrary(client)
        if not library then
            local defaults = Api.get(client, "/book-requests/default-destinations")
            local has_default = type(defaults) == "table" and type(defaults.ebook) == "table" and type(defaults.ebook.libraryId) == "number"
            if not has_default then
                local list, err, errbody = libraries(client)
                if not list then toast().error(Api.errorText(err, errbody)); return end
                if #list == 0 then toast().error(_("No library you can add books to.")); return end
                if #list > 1 then
                    -- A choice to make: ask, remember it, then send.
                    pickLibrary(plugin, catalog, list, false, function(picked)
                        if not picked then return end
                        saveLibrary(client, picked)
                        online(_("Requesting…"), function() post(catalog, candidate, picked, on_done) end)
                    end)
                    return
                end
                library = list[1]
                saveLibrary(client, library)
            end
        end
        post(catalog, candidate, library, on_done)
    end)
end

local function openResults(plugin, catalog, query, candidates, availability)
    local MenuUI = require("bookorbit_menu_ui")
    local function info(i) return type(availability) == "table" and type(availability[i]) == "table" and availability[i] or {} end
    local page
    page = listPage(plugin, catalog, {
        name = "enhancer_requests_results",
        title = _("Request a book"),
        sub = T(_("Results for “%1”"), query),
        entries = function() return candidates end,
        row = function(candidate, iw, index)
            local a = info(index)
            local line = Plan.candidateLine(candidate)
            local icon, tag = "plus", nil
            if a.ownedBookId then icon, tag = "circle-check", _("In your library")
            elseif a.existingRequestId then icon, tag = Plan.statusIcon(a.existingRequestStatus), T(_("Requested · %1"), Plan.statusLabel(a.existingRequestStatus)) end
            local sub = tag and (line ~= "" and (tag .. " · " .. line) or tag) or line
            return coverRow(iw, { title = candidate.title or candidate.displayTitle, sub = sub, icon = icon, url = candidate.coverUrl,
                action = { kind = "enh_result_tap", index = index } })
        end,
        prepare = function(slice)
            local urls = {}
            for _i, candidate in ipairs(slice) do urls[#urls + 1] = candidate.coverUrl end
            return Api.fetchCovers(clientOf(catalog), urls) > 0
        end,
        foot = function(iw) return { MenuUI.row(iw, { icon = "search", label = _("Search again"), action = { kind = "enh_search_again" } }) } end,
        on_action = function(pg, action)
            if action.kind == "enh_search_again" then
                pg:close()
                return Pages.search(plugin, catalog, query)
            end
            if action.kind ~= "enh_result_tap" then return end
            local candidate, a = candidates[action.index], info(action.index)
            if a.ownedBookId then return openBook(catalog, a.ownedBookId) end
            if a.existingRequestId then
                toast().show(T(_("Already requested · %1"), Plan.statusLabel(a.existingRequestStatus)), { icon = Plan.statusIcon(a.existingRequestStatus) })
                return
            end
            local authors = type(candidate.authors) == "table" and candidate.authors[1] or nil
            require("bookorbit_dialog_ui").confirm{ title = _("Request this book?"),
                text = (candidate.title or "?") .. (authors and ("\n" .. authors) or "") .. "\n\n" .. _("BookOrbit looks for an ebook and adds it to your library."),
                ok_label = _("Request"), on_ok = function()
                    submit(plugin, catalog, candidate, function() availability[action.index] = { existingRequestId = -1, existingRequestStatus = "pending" }; pg:refresh() end)
                end }
        end,
    })
    return page
end

--- Searches for `query` and shows the results (annotated with what is already in the library or requested).
function Pages.runSearch(plugin, catalog, query)
    local client = clientOf(catalog)
    online(_("Searching…"), function()
        local candidates, err, errbody = Api.search(client, query, 15)
        if not candidates then toast().error(Api.errorText(err, errbody)); return end
        if #candidates == 0 then toast().show(_("Nothing found"), { icon = "info" }); return end
        local queries = {}
        for _i, candidate in ipairs(candidates) do queries[#queries + 1] = Plan.availabilityQuery(candidate, "ebook") end
        -- If this fails the results still show, just without "In your library" / "Requested".
        local availability = Api.call(client, "POST", "/book-requests/availability", { items = queries })
        local urls = {}
        for i = 1, math.min(#candidates, PER_PAGE) do urls[#urls + 1] = candidates[i].coverUrl end
        pcall(Api.fetchCovers, client, urls)
        openResults(plugin, catalog, query, candidates, type(availability) == "table" and availability or {})
    end)
end

--- Asks what to search for, then searches.
function Pages.search(plugin, catalog, default)
    ask(_("Request a book"), _("Title and author"), default or "", false, _("Search"), function(query)
        query = (query or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if query ~= "" then Pages.runSearch(plugin, catalog, query) end
    end)
end

-- ---------------------------------------------------------------- sign in
local function signIn(plugin, catalog, home)
    local client = clientOf(catalog)
    ask(_("Sign in to book requests"), _("Your BookOrbit web username"), Api.username(client) or client.username or "", false, _("Next"), function(username)
        username = (username or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if username == "" then return end
        ask(_("Password"), T(_("For %1. It is sent once and not stored."), username), "", true, _("Sign in"), function(password)
            if password == "" then return end
            online(_("Signing in…"), function()
                local ok, err = Api.login(client, username, password)
                password = nil  -- luacheck: ignore
                if not ok then toast().error(Api.errorText(err)); return end
                toast().show(T(_("Signed in as %1"), username), { icon = "check" })
                if home then home:refresh() end
            end)
        end)
    end)
end

-- ---------------------------------------------------------------- the home page
function Pages.open(plugin, catalog, from)
    opener = from
    local MenuUI = require("bookorbit_menu_ui")
    local client = clientOf(catalog)
    return listPage(plugin, catalog, {
        name = "enhancer_requests",
        title = _("Book requests"),
        sub = function()
            if not client then return _("Sign in to BookOrbit first") end
            return Api.signedIn(client) and T(_("Signed in as %1"), Api.username(client) or "?") or _("Not signed in")
        end,
        entries = function() return {} end,
        head = function(iw)
            if not client then return {} end
            if not Api.signedIn(client) then
                return { MenuUI.row(iw, { icon = "key-round", label = _("Sign in"), sub = _("BookOrbit web account. The password isn't stored."),
                    sublines = 2, chevron = true, action = { kind = "enh_signin" } }) }
            end
            return {
                MenuUI.row(iw, { icon = "search", label = _("Request a book"), sub = _("Search, then ask BookOrbit to find it"), sublines = 2, chevron = true, action = { kind = "enh_search" } }),
                MenuUI.row(iw, { icon = "library", label = _("Destination library"),
                    sub = (savedLibrary(client) and savedLibrary(client).name) or _("The server's default, or you're asked"), sublines = 2,
                    chevron = true, action = { kind = "enh_dest" } }),
                MenuUI.row(iw, { icon = "list", label = _("My requests"), sub = _("Status, progress and cancelling"), sublines = 2, chevron = true, action = { kind = "enh_mine" } }),
                MenuUI.row(iw, { icon = "log-out", label = _("Sign out"), action = { kind = "enh_signout" } }),
            }
        end,
        row = function() return false end,
        on_action = function(pg, action)
            if action.kind == "enh_signin" then return signIn(plugin, catalog, pg) end
            if action.kind == "enh_search" then return Pages.search(plugin, catalog) end
            if action.kind == "enh_dest" then
                return online(_("Loading libraries…"), function()
                    local list, err, errbody = libraries(client)
                    if not list then toast().error(Api.errorText(err, errbody)); return end
                    pickLibrary(plugin, catalog, list, true, function(picked) saveLibrary(client, picked); pg:refresh() end)
                end)
            end
            if action.kind == "enh_mine" then return Pages.openMine(plugin, catalog, pg) end
            if action.kind == "enh_signout" then
                require("bookorbit_dialog_ui").confirm{ title = _("Sign out?"), text = _("The Kobo forgets this sign-in. Your requests stay."),
                    ok_label = _("Sign out"), on_ok = function()
                        if not NetworkMgr:isConnected() then
                            Api.logout(client, true)  -- no Wi-Fi: just forget it here (the session stays listed in BookOrbit until revoked)
                            return pg:refresh()
                        end
                        online(_("Signing out…"), function() Api.logout(client); pg:refresh() end)
                    end }
            end
        end,
    })
end

return Pages
