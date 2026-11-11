--[[--
What BookOrbit has saved on this device, for the settings menu and the
background prefetch: counts and sizes, and clearing. Covers are the .jpg files
in cache/bookorbit (book covers and author portraits share it); saved lists are
the files in cache/bookorbit/lists.
--]]
local DataStorage = require("datastorage")
local Plan = require("enhancer_cache_plan")
local util = require("util")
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

--- { covers =, cover_bytes =, lists = } (lists excludes the .old backups).
function Tools.stats()
    local covers, bytes = Tools.coverFiles(), 0
    for _i, f in ipairs(covers) do bytes = bytes + f.size end
    return { covers = #covers, cover_bytes = bytes, lists = #files(Tools.listDir(), "%.lua$") }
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

--- Removes saved list pages and their .old backups. Returns how many pages.
function Tools.clearLists()
    local n = removeAll(files(Tools.listDir(), "%.lua$"))
    removeAll(files(Tools.listDir(), "%.old$"))
    logger.info("[enhancer] cache: cleared", n, "saved lists")
    return n
end

--- Where BookOrbit's saved-list store keeps the page for `key` (its own file-name rule).
function Tools.listPath(key)
    return Tools.listDir() .. "/" .. require("ffi/sha2").md5(key) .. ".lua"
end

--- Saves a list page in BookOrbit's saved-list store, in its format, without its per-save folder
--- scan (with hundreds of saved lists, that scan on every save is slow). Pair with pruneLists.
function Tools.writeList(key, body, now)
    if type(body) ~= "table" or not util.makePath(Tools.listDir()) then return false end
    local path = Tools.listPath(key)
    local store = require("luasettings"):open(path)
    store:saveSetting("key", key)
    store:saveSetting("saved_at", now or os.time())
    store:saveSetting("body", body)
    store:flush()
    os.remove(path .. ".old")
    return true
end

--- Removes the oldest saved lists beyond `max` (one pass over the folder). Returns how many.
function Tools.pruneLists(max)
    local list = files(Tools.listDir(), "%.lua$")
    local removed = 0
    for _i, path in ipairs(Plan.excess(list, max)) do
        if os.remove(path) then removed = removed + 1 end
        os.remove(path .. ".old")
    end
    return removed
end

--- Removes leftover .old backups beside saved lists: KOReader writes one each time a
--- page is saved over, and BookOrbit's pruning never looks at them.
function Tools.removeListBackups()
    return removeAll(files(Tools.listDir(), "%.old$"))
end

return Tools
