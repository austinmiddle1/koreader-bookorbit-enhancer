--[[--
The details store: each book's page (description, publisher, pages, formats...) kept on the device so every
book opens offline. Spec: docs/spec/book-details-and-queue.md. What is kept, and which books need fetching,
is in enhancer_details_plan.lua (unit tested); this is the SQLite file.

A separate file from the catalog (the catalog is replaced on every sync). Scoped to the account: a store
from another server or user never answers. Open, write and close only in the main process.
--]]
local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local rapidjson = require("rapidjson")
local util = require("util")

local Details = { VERSION = 1 }

function Details.path() return DataStorage:getDataDir() .. "/cache/enhancer/details.sqlite3" end

local SCHEMA = [[
CREATE TABLE IF NOT EXISTS details (book_id INTEGER PRIMARY KEY, updated_at TEXT, fetched_at INTEGER, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
]]

local conn

local function open(create)
    if conn then return conn end
    if not create and lfs.attributes(Details.path(), "mode") ~= "file" then return nil end
    util.makePath(DataStorage:getDataDir() .. "/cache/enhancer")
    local ok, c = pcall(SQ3.open, Details.path())
    if not ok then
        logger.warn("[enhancer] details: can't open:", c)
        return nil
    end
    c:exec(SCHEMA)
    conn = c
    return conn
end

function Details.close()
    if conn then pcall(conn.close, conn) end
    conn = nil
end

local function meta(c, key)
    local row = c:prepare("SELECT value FROM meta WHERE key = ?"):bind(key):step()
    return row and row[1] or nil
end

--- Makes the store belong to `account`; a store of another account (or version) is emptied first.
function Details.claim(account)
    local c = open(true)
    if not c then return false end
    if meta(c, "account") ~= account or meta(c, "version") ~= tostring(Details.VERSION) then
        c:exec("DELETE FROM details; DELETE FROM meta;")
        local put = c:prepare("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)")
        put:reset():bind("account", account):step()
        put:reset():bind("version", tostring(Details.VERSION)):step()
    end
    return true
end

--- True if the store exists and belongs to `account`.
function Details.belongsTo(account)
    local c = open(false)
    return c ~= nil and account ~= nil and meta(c, "account") == account
end

--- id -> stored updatedAt, for the planner. A page stored before the similar-books list was kept (no "similarIds" in
--- it) is reported with no version, so the next syncs fetch it again; it keeps answering until then.
function Details.have()
    local c = open(false)
    local out = {}
    if not c then return out end
    local stmt = c:prepare([[SELECT book_id, CASE WHEN json LIKE '%"similarIds"%' THEN updated_at ELSE '' END FROM details]])
    local row = stmt:step()
    while row do
        out[tonumber(row[1])] = row[2]
        row = stmt:step()
    end
    stmt:close()
    return out
end

--- Stores stripped details: list of { id =, updatedAt =, detail = <stripped table> }.
function Details.put(list)
    local c = open(true)
    if not c or #list == 0 then return 0 end
    local put = c:prepare("INSERT OR REPLACE INTO details (book_id, updated_at, fetched_at, json) VALUES (?, ?, ?, ?)")
    c:exec("BEGIN")
    for _i, item in ipairs(list) do
        put:reset():bind(item.id, item.updatedAt or "", os.time(), rapidjson.encode(item.detail)):step()
    end
    c:exec("COMMIT")
    return #list
end

--- Drops rows of books no longer in the library (ids: set of present ids).
function Details.prune(present)
    local c = open(false)
    if not c then return 0 end
    local gone = {}
    for id in pairs(Details.have()) do
        if not present[id] then gone[#gone + 1] = id end
    end
    if #gone > 0 then
        c:exec("BEGIN")
        local del = c:prepare("DELETE FROM details WHERE book_id = ?")
        for _i, id in ipairs(gone) do del:reset():bind(id):step() end
        c:exec("COMMIT")
    end
    return #gone
end

--- One book's stored detail (a table) and when it was fetched, or nil.
function Details.get(book_id)
    local c = open(false)
    if not c then return nil end
    local row = c:prepare("SELECT json, fetched_at FROM details WHERE book_id = ?"):bind(tonumber(book_id)):step()
    if not row then return nil end
    local ok, detail = pcall(rapidjson.decode, row[1])
    if not ok or type(detail) ~= "table" then return nil end
    return detail, tonumber(row[2])
end

--- Changes one stored page in place: fn(detail) edits the table. Keeps its updatedAt.
function Details.update(book_id, fn)
    local c = open(false)
    if not c then return false end
    local row = c:prepare("SELECT json, updated_at, fetched_at FROM details WHERE book_id = ?"):bind(tonumber(book_id)):step()
    if not row then return false end
    local ok, detail = pcall(rapidjson.decode, row[1])
    if not ok or type(detail) ~= "table" then return false end
    fn(detail)
    c:prepare("UPDATE details SET json = ? WHERE book_id = ?"):bind(rapidjson.encode(detail), tonumber(book_id)):step()
    return true
end

function Details.count()
    local c = open(false)
    if not c then return 0 end
    local row = c:prepare("SELECT COUNT(*) FROM details"):step()
    return row and tonumber(row[1]) or 0
end

--- Removes the file ("Clear library copy").
function Details.clear()
    Details.close()
    os.remove(Details.path())
end

return Details
