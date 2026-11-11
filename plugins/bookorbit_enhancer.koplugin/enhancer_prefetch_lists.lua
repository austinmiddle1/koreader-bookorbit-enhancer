--[[--
The list half of the background prefetch (enhancer_prefetch.lua runs it, then the covers).
Spec: docs/spec/offline-cache-and-settings.md.

Fetches what BookOrbit's list screens ask the server for and saves it where they look for it
(BookOrbit's saved-list store, under the same keys), so the lists open offline without ever having
been visited:
  - the Shelves lists (libraries, collections, SmartScopes);
  - the Series and Authors lists, every page, plus the page at each A-Z letter;
  - the books of every series and every author on those lists.
The request parameters, and so the keys, come from BookOrbit's own code (run on a stand-in for its
catalog widget): they depend only on the screen size, the saved list/grid choice and the server's
capabilities, none of which need a list to be open.
--]]
local Tools = require("enhancer_cache_tools")
local logger = require("logger")

local Lists = {}

local SECTION_FRESH = 24 * 60 * 60        -- Series/Authors/Shelves pages: fetched again after a day
local ENTRY_FRESH = 7 * 24 * 60 * 60      -- a series' or author's books: after a week
local SECTION_MAX_PAGES = 80
local ENTRY_BATCH = 10                    -- book lists per subprocess, so a suspend can stop between batches
local ENTRY_MAX_PAGES = 5                 -- a series with more than 500 books isn't followed further

local function age(path)
    local lfs = require("libs/libkoreader-lfs")
    local at = lfs.attributes(path, "modification")
    return at and (os.time() - at) or math.huge
end

--- Runs the list prefetch. budget = { sections =, entries =, force =, progress = } (most pages /
--- book lists to fetch; fetch even fresh ones; called with the running total); alive() says
--- whether the sync is still going. Returns { sections = n, entries = m }.
function Lists.run(bo, client, settings, alive, budget)
    local ok, ListCache = pcall(require, "bookorbit_list_cache")
    if not ok then return { sections = 0, entries = 0 } end
    local account = tostring(client.server_url) .. "|" .. tostring(client.username)
    local counts = { sections = 0, entries = 0 }

    -- ---------------------------------------------------- BookOrbit's own parameters
    local function capabilities()
        local Capabilities = require("bookorbit_capabilities")
        local caps = Capabilities.cached(client)
        if caps then return caps end
        local saved = settings.capabilities and settings.capabilities[account]
        if saved then return Capabilities.remember(client, saved) end
        local completed, result = client:runInSubprocess(function() return client:getPluginVersion() end)
        if completed and result and type(result.body) == "table" and not result.err then
            return Capabilities.remember(client, result.body)
        end
        return nil
    end
    local caps = capabilities()
    local Catalog = require("bookorbit_catalog")
    local CatalogUtil = require("bookorbit_catalog_util")
    local stand_in = setmetatable({
        settings = bo.settings,
        client = client,
        default_sort = bo.settings.catalog_sort or "recently_added",
    }, { __index = Catalog })
    local by_offset = caps ~= nil and caps[require("bookorbit_catalog_lists").CAPABILITY] == true

    -- The request BookOrbit sends for a book list, as fetchBookPage builds it.
    local function bookQuery(params)
        local query = CatalogUtil.cloneParams(params)
        query.page = query.page or 1
        query.sort = query.sort or stand_in.default_sort
        query.order = stand_in:effectiveOrder(query)
        query.size = query.size or stand_in:listBookPageSize(query)
        stand_in:listDecorateBookQuery(query)
        return query
    end

    -- ---------------------------------------------------- Series, Authors, Shelves pages
    local function sectionPage(section, params, query)
        local key = ListCache.key(account, query)
        if not budget.force and age(Tools.listPath(key)) < SECTION_FRESH then
            local saved = ListCache.get(key)
            if saved then return saved.body end
        end
        if counts.sections >= budget.sections or not alive() then return nil end
        counts.sections = counts.sections + 1
        if budget.progress then budget.progress(counts.sections + counts.entries) end
        local completed, result = client:runInSubprocess(function() return client:catalogSection(section, params) end)
        if completed and result and type(result.body) == "table" and not result.err then
            Tools.writeList(key, result.body)
            return result.body
        end
        return nil
    end

    for _i, section in ipairs({ "libraries", "collections", "smart-scopes" }) do
        sectionPage(section, nil, { _section = section })
    end

    local entries = { series = {}, authors = {} }
    for _i, section in ipairs({ "series", "authors" }) do
        local ok_params, base = pcall(function() return stand_in:listSectionParams(section, {}) end)
        if not ok_params or type(base) ~= "table" then
            local size = settings.section_sizes and settings.section_sizes[section]
            base = size and { size = size } or nil
        end
        if base then
            local function get(extra)
                local params = {}
                for k, v in pairs(base) do params[k] = v end
                for k, v in pairs(extra) do params[k] = v end
                local query = { _section = section }
                for k, v in pairs(params) do query[k] = v end
                return sectionPage(section, params, query)
            end
            local buckets
            for n = 1, SECTION_MAX_PAGES do
                local extra = {}
                if n > 1 then
                    if by_offset and base.size then extra.offset = (n - 1) * base.size else extra.page = n end
                end
                local body = get(extra)
                if body then
                    if n == 1 then buckets = body.buckets end
                    for _j, entry in ipairs(body.items or {}) do entries[section][#entries[section] + 1] = entry end
                end
                if not body or body.hasNext ~= true then break end
            end
            -- The A-Z rail jumps to where a letter starts (an exact offset), which is usually not
            -- a page boundary; those pages' entries are already listed, so only save them.
            if by_offset and base.size and type(buckets) == "table" then
                for _j, bucket in ipairs(buckets) do
                    local index = tonumber(bucket.index)
                    if index and index > 0 and not get({ offset = index }) then break end
                end
            end
        end
    end

    -- ---------------------------------------------------- the books of each series and author
    -- Opening one asks for its books (the whole list is one page of up to 100), under a request
    -- that depends on the entry: a series by its id (or name), an author by id and sorted by series.
    local jobs = {}
    local function addJob(params)
        local built, query = pcall(bookQuery, params)
        if not built then return end
        local key = ListCache.key(account, query)
        if budget.force or age(Tools.listPath(key)) >= ENTRY_FRESH then jobs[#jobs + 1] = { query = query, key = key } end
    end
    for _i, entry in ipairs(entries.series) do
        local built, params = pcall(stand_in.paramsForEntry, stand_in, "series", entry)
        if built then addJob(params) end
    end
    for _i, entry in ipairs(entries.authors) do
        local name = entry.id or entry.title
        if name then addJob({ author = name, sort = "series" }) end
    end

    local index = 1
    while index <= #jobs and counts.entries < budget.entries and alive() do
        local batch = {}
        while #batch < ENTRY_BATCH and index <= #jobs and counts.entries + #batch < budget.entries do
            batch[#batch + 1] = jobs[index]
            index = index + 1
        end
        local queries = {}
        for i, job in ipairs(batch) do queries[i] = job.query end
        local completed, result = client:runInSubprocess(function()
            local out = {}
            for i, query in ipairs(queries) do
                local body, err = client:catalogBooks(query)
                out[i] = (type(body) == "table" and not err) and body or false
            end
            return out
        end)
        if not completed then break end
        if budget.progress then budget.progress(counts.sections + counts.entries + #batch) end
        local bodies = (result and type(result.body) == "table") and result.body or {}
        for i, job in ipairs(batch) do
            counts.entries = counts.entries + 1
            local body = bodies[i]
            if type(body) == "table" then
                Tools.writeList(job.key, body)
                -- A long list continues on further pages, which the screen also asks for.
                if body.hasNext == true then
                    local more = job.query
                    for page = (tonumber(more.page) or 1) + 1, ENTRY_MAX_PAGES do
                        if not alive() then break end
                        local next_query = CatalogUtil.cloneParams(more)
                        next_query.page, next_query.offset = page, nil
                        local fetched, got = client:runInSubprocess(function() return client:catalogBooks(next_query) end)
                        local next_body = fetched and got and got.body
                        if type(next_body) ~= "table" or got.err then break end
                        Tools.writeList(ListCache.key(account, next_query), next_body)
                        if next_body.hasNext ~= true then break end
                    end
                end
            end
        end
    end
    if #jobs > index - 1 then logger.info("[enhancer] prefetch: ", #jobs - (index - 1), "book lists still to fetch") end
    return counts
end

return Lists
