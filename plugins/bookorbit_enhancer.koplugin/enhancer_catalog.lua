--[[--
The local catalog, as the rest of the plugin sees it: answers for the requests BookOrbit's list
screens send the server, built from the SQLite file. Spec: docs/spec/local-catalog.md.

Every answer is nil when the catalog can't give one (no catalog yet, a request it doesn't store,
an error), and the caller then falls through to the old saved pages.
--]]
local Plan = require("enhancer_catalog_plan")
local Store = require("enhancer_catalog_store")
local logger = require("logger")

local Catalog = { reader = nil }

local function reader()
    if not Catalog.reader then Catalog.reader = Store.open() end
    return Catalog.reader
end

--- Closes the file (before a sync swaps a new one in, or to forget a stale handle).
function Catalog.close()
    if Catalog.reader then Catalog.reader:close() end
    Catalog.reader = nil
end

function Catalog.available()
    return reader() ~= nil
end

--- When the catalog was last filled (seconds), or nil.
function Catalog.syncedAt()
    local r = reader()
    return r and tonumber(r:meta("walked_at")) or nil
end

--- True if the catalog was copied from this server and user (account = "server|user"). A catalog
--- from another account must never answer, even offline.
function Catalog.belongsTo(account)
    local r = reader()
    return r ~= nil and account ~= nil and r:meta("account") == account
end

--- Meta value of the catalog (strings), or nil.
function Catalog.meta(key)
    local r = reader()
    return r and r:meta(key) or nil
end

local function guarded(what, fn)
    local ok, result = pcall(fn)
    if ok then return result end
    logger.warn("[enhancer] catalog:", what, "failed:", result)
    return nil
end

--- The body for a books request (the table BookOrbit sends to client:catalogBooks), or nil.
function Catalog.answerBooks(query)
    local spec = Plan.books(query)
    local r = spec and reader()
    if not r then return nil end
    return guarded("books", function()
        local items, total = r:books(spec)
        return Plan.shapeBooks(spec, items, total, {
            buckets = spec.buckets and r:buckets(spec) or nil,
            counts = spec.series_summary and r:counts(spec) or nil,
        })
    end)
end

--- The body for a Series or Authors list request (client:catalogSection(section, params)), or nil.
function Catalog.answerSection(section, params)
    local spec = Plan.section(section, params)
    local r = spec and reader()
    if not r then return nil end
    return guarded("section", function()
        local entries, total, buckets = r:entries(spec)
        return Plan.shapeSection(spec, entries, total, buckets)
    end)
end

--- The body for a shelf list (libraries, collections, smart-scopes), or nil if none were stored.
function Catalog.answerShelf(section)
    local r = reader()
    if not r or r:meta("shelf_" .. section) ~= "1" then return nil end
    return guarded("shelf", function() return { section = section, items = r:shelf(section) } end)
end

--- Every book's id and updatedAt ({ { id =, updatedAt = }, ... }), or nil without a catalog.
function Catalog.versions()
    local r = reader()
    if not r then return nil end
    return guarded("versions", function() return r:versions() end)
end

return Catalog
