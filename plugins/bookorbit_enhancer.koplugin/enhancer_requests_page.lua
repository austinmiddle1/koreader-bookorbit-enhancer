--[[--
The book-request screens (spec: docs/spec/book-requests.md): a home page (sign in, request a book, my requests,
sign out), the list of your requests, and search results to request from. Built like BookOrbit's own settings
pages (MenuPage, MenuUI); the pure parts are in enhancer_requests_plan.lua, the network in enhancer_requests_api.lua.
--]]
local Api = require("enhancer_requests_api")
local NetworkMgr = require("ui/network/manager")
local Plan = require("enhancer_requests_plan")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Pages = {}

local PER_PAGE = 7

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

    local function build(page, sw, sh)
        local mx = MenuUI.mx()
        local w = sw - 2 * mx
        local iw = MenuUI.rowsIn(w)
        local list = spec.entries and spec.entries() or {}
        if offset >= #list then offset = math.max(0, math.floor((#list - 1) / PER_PAGE) * PER_PAGE) end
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
        for i = offset + 1, math.min(#list, offset + PER_PAGE) do rows[#rows + 1] = spec.row(list[i], iw, i) end
        group(rows)
        if #list > PER_PAGE then
            group({
                MenuUI.row(iw, { icon = "chevron-left", label = _("Previous"), action = offset > 0 and { kind = "enh_rpage", delta = -1 } or nil }),
                MenuUI.row(iw, { icon = "chevron-right", label = T(_("Next · page %1 of %2"), math.floor(offset / PER_PAGE) + 1, math.ceil(#list / PER_PAGE)),
                    action = offset + PER_PAGE < #list and { kind = "enh_rpage", delta = 1 } or nil }),
            })
        end
        if spec.foot then group(spec.foot(iw)) end
        page.panel_rect = Geom:new{ x = 0, y = 0, w = sw, h = sh }
        return BoardUI.vstack({ w = sw, h = sh, pad = { px(6), mx, px(12), mx } }, items)
    end

    local page = MenuPage:new{
        name = spec.name,
        build = build,
        on_action = function(pg, action)
            if type(action) ~= "table" then return true end
            local ok, err = pcall(function()
                if action.kind == "enh_rpage" then
                    offset = math.max(0, offset + action.delta * PER_PAGE)
                    pg:refresh()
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

-- ---------------------------------------------------------------- my requests
local function openMine(plugin, catalog, parent)
    local client = clientOf(catalog)
    local MenuUI = require("bookorbit_menu_ui")
    local items = {}
    local loaded = false
    local page

    local function load()
        online(_("Loading your requests…"), function()
            local body, err = Api.get(client, "/book-requests", { limit = 50, sortBy = "createdAt", sortDir = "desc" })
            if not body then
                toast().error(Api.errorText(err))
                if err == "signed_out" and parent then parent:refresh() end
                return
            end
            items, loaded = {}, true
            for _i, item in ipairs(type(body.items) == "table" and body.items or {}) do items[#items + 1] = item end
            if page then page:refresh() end
        end)
    end

    local function cancel(pg, item)
        require("bookorbit_dialog_ui").confirm{ title = _("Cancel this request?"), text = item.title or "",
            ok_label = _("Cancel request"), on_ok = function()
                online(_("Cancelling…"), function()
                    local body, err = Api.call(client, "POST", "/book-requests/" .. tostring(item.id) .. "/cancel")
                    if not body then toast().error(Api.errorText(err)); return end
                    toast().show(_("Request cancelled"), { icon = "x" })
                    load()
                end)
            end }
    end

    page = listPage(plugin, catalog, {
        name = "enhancer_requests_mine",
        title = _("My requests"),
        sub = function(n) return loaded and (n == 0 and _("Nothing requested yet") or T(_("%1 requests · tap an open one to cancel it"), n)) or _("Loading…") end,
        entries = function() return items end,
        head = function(iw) return { MenuUI.row(iw, { icon = "refresh-cw", label = _("Refresh"), action = { kind = "enh_reload" } }) } end,
        row = function(item, iw)
            local download = type(item.download) == "table" and item.download or nil
            local label = Plan.statusLabel(item.status, download and download.progressPercent)
            local authors = type(item.authors) == "table" and table.concat(item.authors, ", ", 1, math.min(#item.authors, 2)) or nil
            local sub = authors and authors ~= "" and (authors .. " · " .. label) or label
            return MenuUI.row(iw, { icon = Plan.statusIcon(item.status), label = item.title or "?", sub = sub, sublines = 1, h = 58,
                action = { kind = "enh_request_tap", item = item } })
        end,
        on_action = function(pg, action)
            if action.kind == "enh_reload" then return load() end
            if action.kind ~= "enh_request_tap" then return end
            local item = action.item
            if Plan.isOpen(item.status) then return cancel(pg, item) end
            if item.status == "available" and item.matchedBookId then
                pg:close()
                if parent then parent:close() end
                return catalog:loadBookDetail(item.matchedBookId)
            end
            local reason = item.statusReason
            toast().show(type(reason) == "string" and reason ~= "" and reason or Plan.statusLabel(item.status), { icon = Plan.statusIcon(item.status) })
        end,
    })
    load()
    return page
end

-- ---------------------------------------------------------------- search and request
local function submit(catalog, candidate, on_done)
    local client = clientOf(catalog)
    online(_("Requesting…"), function()
        local body, err = Api.call(client, "POST", "/book-requests", Plan.payload(candidate, "ebook"))
        if not body then toast().error(Api.errorText(err)); return end
        toast().show(body.subscribed and _("Already requested. You'll get it too.") or _("Requested. BookOrbit is looking for it."), { icon = "check" })
        if on_done then on_done() end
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
            return MenuUI.row(iw, { icon = icon, label = candidate.title or candidate.displayTitle or "?", sub = sub, sublines = 1, h = 58,
                action = { kind = "enh_result_tap", index = index } })
        end,
        foot = function(iw) return { MenuUI.row(iw, { icon = "search", label = _("Search again"), action = { kind = "enh_search_again" } }) } end,
        on_action = function(pg, action)
            if action.kind == "enh_search_again" then
                pg:close()
                return Pages.search(plugin, catalog, query)
            end
            if action.kind ~= "enh_result_tap" then return end
            local candidate, a = candidates[action.index], info(action.index)
            if a.ownedBookId then
                pg:close()
                return catalog:loadBookDetail(a.ownedBookId)
            end
            if a.existingRequestId then
                toast().show(T(_("Already requested · %1"), Plan.statusLabel(a.existingRequestStatus)), { icon = Plan.statusIcon(a.existingRequestStatus) })
                return
            end
            local authors = type(candidate.authors) == "table" and candidate.authors[1] or nil
            require("bookorbit_dialog_ui").confirm{ title = _("Request this book?"),
                text = (candidate.title or "?") .. (authors and ("\n" .. authors) or "") .. "\n\n" .. _("BookOrbit looks for an ebook and adds it to your library."),
                ok_label = _("Request"), on_ok = function()
                    submit(catalog, candidate, function() availability[action.index] = { existingRequestId = -1, existingRequestStatus = "pending" }; pg:refresh() end)
                end }
        end,
    })
    return page
end

--- Asks what to search for, searches, and shows the results (annotated with what is already in the library or requested).
function Pages.search(plugin, catalog, default)
    local client = clientOf(catalog)
    ask(_("Request a book"), _("Title and author"), default or "", false, _("Search"), function(query)
        query = (query or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if query == "" then return end
        online(_("Searching…"), function()
            local candidates, err = Api.search(client, query, 15)
            if not candidates then toast().error(Api.errorText(err)); return end
            if #candidates == 0 then toast().show(_("Nothing found"), { icon = "info" }); return end
            local queries = {}
            for _i, candidate in ipairs(candidates) do queries[#queries + 1] = Plan.availabilityQuery(candidate, "ebook") end
            -- If this fails the results still show, just without "In your library" / "Requested".
            local availability = Api.call(client, "POST", "/book-requests/availability", { items = queries })
            openResults(plugin, catalog, query, candidates, type(availability) == "table" and availability or {})
        end)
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
function Pages.open(plugin, catalog)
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
                MenuUI.row(iw, { icon = "list", label = _("My requests"), sub = _("Status, progress and cancelling"), sublines = 2, chevron = true, action = { kind = "enh_mine" } }),
                MenuUI.row(iw, { icon = "log-out", label = _("Sign out"), action = { kind = "enh_signout" } }),
            }
        end,
        row = function() return false end,
        on_action = function(pg, action)
            if action.kind == "enh_signin" then return signIn(plugin, catalog, pg) end
            if action.kind == "enh_search" then return Pages.search(plugin, catalog) end
            if action.kind == "enh_mine" then return openMine(plugin, catalog, pg) end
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
