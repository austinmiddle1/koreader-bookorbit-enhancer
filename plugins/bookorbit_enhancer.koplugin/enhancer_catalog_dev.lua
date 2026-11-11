--[[--
Dev-only commands for the local catalog, started from the emulator through scripts/tap.sh's command file
(see enhancer_devinput.lua): "catalog sync" fills the catalog from the live server, "catalog compare" asks
the server and the catalog the same questions and writes the differences to <data dir>/catalog-compare.txt
(and the log). Nothing here runs on the Kobo unless someone sends it the command.
--]]
local Catalog = require("enhancer_catalog")
local DataStorage = require("datastorage")
local Trapper = require("ui/trapper")
local logger = require("logger")
local rapidjson = require("rapidjson")

local Dev = {}

local function client()
    local WifiSync = require("enhancer_wifisync")
    local bo = WifiSync.ui and WifiSync.ui.bookorbit
    return bo and bo:newClient(), bo
end

local function server(c, call, ...)
    local args = { ... }
    local completed, result = c:runInSubprocess(function() return c[call](c, unpack(args)) end)
    return completed and result and type(result.body) == "table" and result.body or nil
end

-- ---------------------------------------------------------------- comparing
local function ids(body)
    local out = {}
    for _i, item in ipairs(body.items or {}) do out[#out + 1] = tostring(item.id) end
    return table.concat(out, ",")
end

local function bucketsText(body)
    local out = {}
    for _i, b in ipairs(body.buckets or {}) do out[#out + 1] = tostring(b.key) .. "@" .. tostring(tonumber(b.index)) end
    return table.concat(out, " ")
end

local function summaryText(body)
    local s = body.seriesSummary
    if type(s) ~= "table" then return "-" end
    return string.format("%s/%s/%s", tostring(s.total), tostring(s.finished), tostring(s.reading))
end

local function flag(v) return v == true and "t" or "f" end

local FIELDS_BOOKS = {
    { "ids", ids }, { "total", function(b) return tostring(tonumber(b.total)) end },
    { "page", function(b) return tostring(tonumber(b.page)) end },
    { "size", function(b) return tostring(tonumber(b.size)) end },
    { "hasNext", function(b) return flag(b.hasNext) end }, { "hasPrevious", function(b) return flag(b.hasPrevious) end },
    { "offset", function(b) return tostring(tonumber(b.offset)) end },
    { "buckets", bucketsText }, { "seriesSummary", summaryText },
}
local FIELDS_SECTION = {
    { "entries", function(b)
        local out = {}
        for _i, e in ipairs(b.items or {}) do out[#out + 1] = tostring(e.id) end
        return table.concat(out, ",")
    end },
    { "total", function(b) return tostring(tonumber(b.total)) end },
    { "page", function(b) return tostring(tonumber(b.page)) end },
    { "hasNext", function(b) return flag(b.hasNext) end }, { "hasPrevious", function(b) return flag(b.hasPrevious) end },
    { "offset", function(b) return tostring(tonumber(b.offset)) end },
    { "buckets", bucketsText }, { "sort", function(b) return tostring(b.sort) end },
}

local function diff(fields, a, b)
    local out = {}
    for _i, f in ipairs(fields) do
        local x, y = f[2](a), f[2](b)
        if x ~= y then out[#out + 1] = string.format("%s: server=%s local=%s", f[1], x:sub(1, 240), y:sub(1, 240)) end
    end
    return out
end

local function describe(q)
    local keys = {}
    for k in pairs(q) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _i, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(q[k]) end
    return table.concat(out, "&")
end

function Dev.compare()
    local c, bo = client()
    if not c then return logger.warn("[enhancer] catalog dev: BookOrbit isn't loaded") end
    Trapper:wrap(function()
        local report, checked, bad, skipped = {}, 0, 0, 0
        local function check(label, q, call, answer, fields)
            local want = server(c, call, label == "section" and q.section or q, label == "section" and q.params or nil)
            local got = answer()
            if not want then skipped = skipped + 1; report[#report + 1] = "SKIP (server gave nothing) " .. describe(q.params or q); return end
            if not got then skipped = skipped + 1; report[#report + 1] = "SKIP (catalog gave nothing) " .. describe(q.params or q); return end
            checked = checked + 1
            local d = diff(fields, want, got)
            if #d > 0 then
                bad = bad + 1
                report[#report + 1] = "DIFF " .. describe(q.params or q)
                for _i, line in ipairs(d) do report[#report + 1] = "     " .. line end
            end
        end
        local function books(q) check("books", q, "catalogBooks", function() return Catalog.answerBooks(q) end, FIELDS_BOOKS) end
        local function section(name, params)
            check("section", { section = name, params = params }, "catalogSection",
                function() return Catalog.answerSection(name, params) end, FIELDS_SECTION)
        end

        -- every sort, both ways, two pages
        for _i, sort in ipairs({ "title", "author", "series", "recently_added", "recently_updated", "recently_read" }) do
            for _j, order in ipairs({ "asc", "desc" }) do
                for page = 1, 2 do books({ sort = sort, order = order, page = page, size = 20 }) end
            end
        end
        -- the Library as the screen asks it: buckets, offset paging, and a jump to every letter
        local first = server(c, "catalogBooks", { sort = "title", order = "asc", page = 1, size = 12, buckets = 1 })
        books({ sort = "title", order = "asc", page = 1, size = 12, buckets = 1 })
        books({ sort = "author", order = "asc", page = 1, size = 12, buckets = 1 })
        books({ sort = "title", order = "desc", page = 1, size = 12, buckets = 1 })
        for _i, b in ipairs(first and first.buckets or {}) do
            books({ sort = "title", order = "asc", offset = tonumber(b.index), size = 12, buckets = 1 })
        end
        -- filters
        for _i, status in ipairs({ "reading", "finished", "unread" }) do
            books({ sort = "title", order = "asc", page = 1, size = 24, readStatus = status, buckets = 1 })
        end
        for _i, fmt in ipairs({ "epub", "pdf" }) do books({ sort = "title", order = "asc", page = 1, size = 24, format = fmt }) end
        local sample = server(c, "catalogBooks", { sort = "title", order = "asc", page = 1, size = 6 })
        local list = {}
        for _i, item in ipairs(sample and sample.items or {}) do list[#list + 1] = tostring(item.id) end
        if #list > 0 then books({ ids = table.concat(list, ","), sort = "title", page = 1, size = 48 }) end
        books({ readStatus = "reading", sort = "recently_read", order = "desc", page = 1, size = 10 })
        -- series and authors pages (the first 25 of each, by the screen's own request)
        local series = server(c, "catalogSection", "series", { size = 25, page = 1 })
        for _i, entry in ipairs(series and series.items or {}) do
            local seriesId = tonumber(entry.seriesId)
            books(seriesId and { seriesId = seriesId, sort = "title", order = "asc", page = 1, size = 100 }
                or { series = entry.id, sort = "title", order = "asc", page = 1, size = 100 })
        end
        local authors = server(c, "catalogSection", "authors", { size = 25, page = 1 })
        for _i, entry in ipairs(authors and authors.items or {}) do
            books({ author = entry.id or entry.title, sort = "series", order = "asc", page = 1, size = 100 })
        end
        -- search, as the search screen sends it
        for _i, term in ipairs({ "the", "dun", "king", "a", "zz", "harry", "oreilly", "for dummies", "é" }) do
            books({ q = term, sort = "title", page = 1, size = 48 })
            section("authors", { q = term, size = 12 })
            section("series", { q = term, size = 12 })
        end
        -- the Series and Authors lists, pages and jumps
        for _i, name in ipairs({ "series", "authors" }) do
            for page = 1, 3 do section(name, { size = 10, page = page }) end
            section(name, { size = 10, sort = "name_desc", page = 1 })
            local top = server(c, "catalogSection", name, { size = 10, page = 1 })
            for _j, b in ipairs(top and top.buckets or {}) do section(name, { size = 10, offset = tonumber(b.index) }) end
        end

        local text = string.format("compared %d requests: %d differ, %d skipped\n%s\n", checked, bad, skipped, table.concat(report, "\n"))
        local path = DataStorage:getDataDir() .. "/catalog-compare.txt"
        local f = io.open(path, "w")
        if f then f:write(text); f:close() end
        logger.info(string.format("[enhancer] catalog compare: %d requests, %d differ, %d skipped (see %s)", checked, bad, skipped, path))
        if bo then pcall(function() require("enhancer_catalog").close() end) end
    end)
end

function Dev.sync(force)
    local c = client()
    if not c then return logger.warn("[enhancer] catalog dev: BookOrbit isn't loaded") end
    Trapper:wrap(function()
        local started = os.time()
        local result = require("enhancer_catalog_sync").run(c, { force = force ~= false,
            account = tostring(c.server_url) .. "|" .. tostring(c.username) })
        logger.info("[enhancer] catalog sync:", rapidjson.encode(result), "in", os.time() - started, "s")
    end)
end

--- Fetches a few book details and writes their size and fields to <data dir>/details-probe.txt.
function Dev.probe()
    local c = client()
    if not c then return logger.warn("[enhancer] catalog dev: BookOrbit isn't loaded") end
    Trapper:wrap(function()
        local list = server(c, "catalogBooks", { sort = "title", order = "asc", page = 1, size = 5 })
        local out = {}
        local started = os.time()
        for _i, item in ipairs(list and list.items or {}) do
            local t0 = os.clock()
            local body = server(c, "catalogBook", item.id)
            local text = body and rapidjson.encode(body) or "nil"
            out[#out + 1] = string.format("book %s: %d bytes, %.2fs", tostring(item.id), #text, os.clock() - t0)
            if _i == 1 and body then out[#out + 1] = text:sub(1, 6000) end
        end
        local f = io.open(DataStorage:getDataDir() .. "/details-probe.txt", "w")
        if f then f:write(table.concat(out, "\n"), "\nwall seconds ", os.time() - started, "\n"); f:close() end
        logger.info("[enhancer] details probe written")
    end)
end

--- verb: "sync" | "syncquick" | "compare" | "probe"
function Dev.run(verb)
    if verb == "sync" then return Dev.sync(true) end
    if verb == "syncquick" then return Dev.sync(false) end
    if verb == "compare" then return Dev.compare() end
    if verb == "probe" then return Dev.probe() end
    logger.warn("[enhancer] catalog dev: unknown command", verb)
end

return Dev
