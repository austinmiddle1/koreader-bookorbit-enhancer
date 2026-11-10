--[[--
A small local copy of the BookOrbit book data the catalog has shown, so the On
device list can be built with no server. Filled from list pages, the dashboard
and book details as BookOrbit saves them. Bounded to MAX books, newest seen kept.
--]]
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local BookStore = { MAX = 2000 }

-- What the list and mosaic views read from a book, plus enough to label it.
local FIELDS = {
    "id", "title", "subtitle", "authors", "author", "seriesName", "seriesNumber", "series",
    "hasCover", "updatedAt", "progressPercentage", "readStatus", "format", "formats",
}

local store, dirty = nil, false
local FLUSH_DELAY = 30  -- page turns harvest often; write at most every 30 s

local function path()
    return DataStorage:getDataDir() .. "/cache/enhancer/books.lua"
end

local function open()
    if store then return store end
    lfs.mkdir(DataStorage:getDataDir() .. "/cache")
    lfs.mkdir(DataStorage:getDataDir() .. "/cache/enhancer")
    store = LuaSettings:open(path())
    return store
end

local function slim(book)
    local out = {}
    for _i, k in ipairs(FIELDS) do out[k] = book[k] end
    return out
end

local function prune(books)
    local list = {}
    for id, entry in pairs(books) do table.insert(list, { id = id, t = entry.seen or 0 }) end
    if #list <= BookStore.MAX then return end
    table.sort(list, function(a, b) return a.t > b.t end)
    for i = BookStore.MAX + 1, #list do books[list[i].id] = nil end
end

function BookStore.harvest(items)
    if type(items) ~= "table" then return end
    local s = open()
    local books = s:readSetting("books") or {}
    local now, n, added = os.time(), 0, 0
    for _i, book in ipairs(items) do
        if type(book) == "table" and type(book.id) == "number" and book.title then
            local key = tostring(book.id)
            if not books[key] then added = added + 1 end
            books[key] = { book = slim(book), seen = now }
            n = n + 1
        end
    end
    if n == 0 then return end
    if added > 0 then prune(books) end
    s:saveSetting("books", books)
    if not dirty then
        dirty = true
        require("ui/uimanager"):scheduleIn(FLUSH_DELAY, BookStore.flush)
    end
end

function BookStore.flush()
    if not dirty or not store then return end
    dirty = false
    require("ui/uimanager"):unschedule(BookStore.flush)
    local ok, err = pcall(store.flush, store)
    if not ok then logger.warn("[enhancer] bookstore: flush failed:", err) end
end

function BookStore.harvestDashboard(dashboard)
    local items = {}
    local function add(list)
        for _i, b in ipairs(type(list) == "table" and list or {}) do table.insert(items, b) end
    end
    add(dashboard.continueReading)
    add(dashboard.discover)
    for _k, list in pairs(type(dashboard.boardShelves) == "table" and dashboard.boardShelves or {}) do add(list) end
    if type(dashboard.yearAgo) == "table" then add({ dashboard.yearAgo.book }) end
    BookStore.harvest(items)
end

-- BookOrbit's cover cache names files <id>_<digits of updatedAt>.jpg; finding
-- one gives back an updatedAt that maps to the same file.
local function cachedCoverToken(book_id)
    local dir = DataStorage:getDataDir() .. "/cache/bookorbit"
    local prefix = tostring(book_id) .. "_"
    local ok, iter, st = pcall(lfs.dir, dir)
    if not ok then return nil end
    for name in iter, st do
        if name:sub(1, #prefix) == prefix then
            local token = name:match("^%d+_(%d+)%.jpg$")
            if token then return token end
        end
    end
    return nil
end

local function titleFromFile(file_path)
    local ok, props = pcall(function()
        local DocSettings = require("docsettings")
        if not DocSettings:hasSidecarFile(file_path) then return nil end
        return DocSettings:open(file_path):readSetting("doc_props")
    end)
    if ok and type(props) == "table" and props.title and props.title ~= "" then
        return props.title, props.authors
    end
    local name = tostring(file_path):gsub(".*/", ""):gsub("%.[^%.]+$", "")
    return name
end

--- A book table for the list views: the stored one, else built from the file.
function BookStore.bookFor(book_id, file_path)
    local books = open():readSetting("books") or {}
    local entry = books[tostring(book_id)]
    if entry and entry.book then return entry.book end
    local title, authors = titleFromFile(file_path)
    local book = { id = tonumber(book_id) or book_id, title = title }
    if authors then book.authors = { authors } end
    local token = cachedCoverToken(book_id)
    if token then
        book.hasCover = true
        book.updatedAt = token
    end
    logger.dbg("[enhancer] bookstore: built", book_id, "from the file")
    return book
end

return BookStore
