--[[--
What BookOrbit has saved on this device, for the settings menu and the
background prefetch: counts and sizes, and clearing. Covers are the .jpg files
in cache/bookorbit (book covers and author portraits share it); the library copy is one
SQLite file (enhancer_catalog_store).
--]]
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Tools = {}

function Tools.coverDir()
    return DataStorage:getDataDir() .. "/cache/bookorbit"
end

function Tools.listDir()
    return Tools.coverDir() .. "/lists"
end

local function files(dir, pattern)
    local out = {}
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then return out end
    for name in iter, state do
        if name:match(pattern) then
            local path = dir .. "/" .. name
            local attr = lfs.attributes(path)
            if attr and attr.mode == "file" then
                out[#out + 1] = { path = path, mtime = attr.modification or 0, size = attr.size or 0 }
            end
        end
    end
    return out
end

--- { { path, mtime, size }, ... } for every cover image in the cache.
function Tools.coverFiles()
    return files(Tools.coverDir(), "%.jpg$")
end

--- { covers =, cover_bytes = }
function Tools.stats()
    local covers, bytes = Tools.coverFiles(), 0
    for _i, f in ipairs(covers) do bytes = bytes + f.size end
    return { covers = #covers, cover_bytes = bytes }
end

local function removeAll(list)
    local n = 0
    for _i, f in ipairs(list) do
        if os.remove(f.path) then n = n + 1 end
    end
    return n
end

--- Removes every cover image (not icons or anything else). Returns how many.
function Tools.clearCovers()
    local n = removeAll(Tools.coverFiles())
    logger.info("[enhancer] cache: cleared", n, "covers")
    return n
end

--- The library copy (catalog.sqlite3): its size on disk and how many books it holds, or nil if there is none.
function Tools.catalogStats()
    local ok, info = pcall(function()
        local Store = require("enhancer_catalog_store")
        local attr = lfs.attributes(Store.path(), "size")
        if not attr then return nil end
        local Catalog = require("enhancer_catalog")
        return { bytes = attr, books = tonumber(Catalog.meta("total")) or 0, at = Catalog.syncedAt() }
    end)
    return ok and info or nil
end

--- Deletes the library copy, and the per-request saved lists older versions of this plugin (and
--- BookOrbit itself) keep; the next sync builds the copy again. Returns how many files went.
function Tools.clearCatalog()
    local Store = require("enhancer_catalog_store")
    require("enhancer_catalog").close()
    local n = 0
    for _i, path in ipairs({ Store.path(), Store.path() .. "-journal", Store.path() .. "-wal", Store.path() .. "-shm" }) do
        if os.remove(path) then n = n + 1 end
    end
    local Details = require("enhancer_details")
    Details.clear()
    pcall(function() require("enhancer_queue").clearAll() end)
    n = n + 1
    n = n + removeAll(files(Tools.listDir(), "%.lua$")) + removeAll(files(Tools.listDir(), "%.old$"))
    logger.info("[enhancer] cache: cleared the library copy and saved lists")
    return n
end

return Tools
