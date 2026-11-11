--[[--
A book entry built from a file on this device, for the offline On device list when the library copy
doesn't have the book (no copy yet, or a book added since the last sync): its title from KOReader's own
metadata or the file name, and its cover if BookOrbit has one cached.
--]]
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")

local LocalBook = {}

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

function LocalBook.fromFile(book_id, file_path)
    local title, authors = titleFromFile(file_path)
    local book = { id = tonumber(book_id) or book_id, title = title }
    if authors then book.authors = { authors } end
    local token = cachedCoverToken(book_id)
    if token then
        book.hasCover = true
        book.updatedAt = token
    end
    return book
end

return LocalBook
