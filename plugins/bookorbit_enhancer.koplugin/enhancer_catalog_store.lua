--[[--
The local catalog's SQLite file. Spec: docs/spec/local-catalog.md.

A *writer* builds a fresh file (catalog.new.sqlite3) during a sync and swaps it over catalog.sqlite3 only
when the walk is complete, so a sync that is cut short leaves the old catalog untouched. A *reader*
answers queries read-only. Open, write and close only in the main process, never across a subprocess
call. The SQL here is the thin part; the planning and response shaping are in enhancer_catalog_plan.lua
(unit tested), and the whole is checked against the live server by enhancer_catalog_compare.lua.

The binding returns integers as 64-bit values: always tonumber() them.
--]]
local DataStorage = require("datastorage")
local Plan = require("enhancer_catalog_plan")
local SQ3 = require("lua-ljsqlite3/init")
local Text = require("enhancer_catalog_text")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local rapidjson = require("rapidjson")
local util = require("util")

local Store = { SCHEMA_VERSION = 3 }

function Store.dir() return DataStorage:getDataDir() .. "/cache/enhancer" end
function Store.path() return Store.dir() .. "/catalog.sqlite3" end
function Store.newPath() return Store.dir() .. "/catalog.new.sqlite3" end

local SCHEMA = [[
CREATE TABLE books (
    id INTEGER PRIMARY KEY,
    blob TEXT NOT NULL,
    title_rank INTEGER,
    author_rank INTEGER, author_rank_desc INTEGER,
    series_rank INTEGER, series_rank_desc INTEGER,
    letter_title TEXT, letter_author TEXT,
    added_at TEXT, updated_at TEXT, last_read_at TEXT,
    series_id INTEGER, series_name TEXT,
    read_bucket TEXT NOT NULL DEFAULT 'unread',
    formats TEXT, search_text TEXT
);
CREATE INDEX books_title ON books(title_rank);
CREATE INDEX books_author ON books(author_rank);
CREATE INDEX books_author_desc ON books(author_rank_desc);
CREATE INDEX books_series ON books(series_rank);
CREATE INDEX books_series_desc ON books(series_rank_desc);
CREATE INDEX books_series_id ON books(series_id);
CREATE TABLE book_authors (book_id INTEGER NOT NULL, name TEXT NOT NULL);
CREATE INDEX book_authors_name ON book_authors(name);
CREATE TABLE entries (
    section TEXT NOT NULL, rank INTEGER NOT NULL,
    name_folded TEXT, letter TEXT, blob TEXT NOT NULL,
    PRIMARY KEY (section, rank)
);
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
]]

local function enc(value) return rapidjson.encode(value) end
local function dec(text) return rapidjson.decode(text) end
local function str(v) return type(v) == "string" and v or nil end
local function num(v) return type(v) == "number" and v or nil end

-- ================================================================ writer
local Writer = {}
Writer.__index = Writer

--- A fresh, empty catalog file to fill.
function Store.create()
    util.makePath(Store.dir())
    os.remove(Store.newPath())
    local conn = SQ3.open(Store.newPath())
    -- A new file thrown away on failure: no journal needed, and much faster.
    conn:exec("PRAGMA journal_mode = OFF; PRAGMA synchronous = OFF;")
    conn:exec(SCHEMA)
    return setmetatable({ conn = conn, rows = 0 }, Writer)
end

function Writer:begin() self.conn:exec("BEGIN") end
function Writer:commitRows() self.conn:exec("COMMIT") end

local function bookFields(item)
    local authors = {}
    for _i, a in ipairs(type(item.authors) == "table" and item.authors or {}) do
        if type(a) == "string" then authors[#authors + 1] = a end
    end
    local formats = {}
    for _i, f in ipairs(type(item.formats) == "table" and item.formats or {}) do
        if type(f) == "string" then formats[#formats + 1] = f:lower() end
    end
    local search = Text.fold(str(item.title)) .. " | " .. Text.fold(table.concat(authors, " | ")) .. " | " .. Text.fold(str(item.seriesName))
    return authors, ("," .. table.concat(formats, ",") .. ","), search
end

-- The rank column a walk fills: ascending walks fill <sort>_rank, descending ones <sort>_rank_desc (the
-- server's descending order is not simply the ascending one reversed: ties, and books without an author or
-- series, order differently, so we store what the server does).
local function rankColumn(sort, order)
    return order == "desc" and (sort .. "_rank_desc") or (sort .. "_rank")
end

--- Adds one page of a sorted walk. sort: "title" | "author" | "series"; order: "asc" | "desc"; first_rank:
--- the 0-based position of the page's first book in that walk. The title (ascending) walk also stores the
--- books themselves.
function Writer:addBooks(sort, order, first_rank, items)
    local rank_col = rankColumn(sort, order)
    local stores_books = sort == "title" and order ~= "desc"
    local insert = self.conn:prepare([[INSERT OR REPLACE INTO books
        (id, blob, title_rank, author_rank, series_rank, letter_title, added_at, updated_at, last_read_at, series_id,
         series_name, read_bucket, formats, search_text)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]])
    local update = self.conn:prepare("UPDATE books SET " .. rank_col .. " = ? WHERE id = ?")
    local del_authors = self.conn:prepare("DELETE FROM book_authors WHERE book_id = ?")
    local add_author = self.conn:prepare("INSERT INTO book_authors (book_id, name) VALUES (?, ?)")
    for i, item in ipairs(items) do
        local id, rank = num(item.id), first_rank + i - 1
        if id then
            local changed = 0
            if not stores_books then
                update:reset():bind(rank, id):step()
                changed = tonumber(self.conn:rowexec("SELECT changes()")) or 0
            end
            if stores_books or (changed == 0 and order ~= "desc") then
                -- (A book missing from the title walk, added while the walks ran, is stored here.)
                local authors, formats, search = bookFields(item)
                insert:reset():bind(id, enc(item),
                    sort == "title" and rank or nil, sort == "author" and rank or nil, sort == "series" and rank or nil,
                    Text.initial(str(item.title)), str(item.addedAt), str(item.updatedAt), str(item.lastReadAt),
                    num(item.seriesId), str(item.seriesName),
                    Plan.readBucket(str(item.readStatus)), formats, search):step()
                del_authors:reset():bind(id):step()
                for _j, name in ipairs(authors) do add_author:reset():bind(id, name):step() end
            end
            self.rows = self.rows + 1
        end
    end
    insert:close(); update:close(); del_authors:close(); add_author:close()
end

--- Gives every book its A-Z letter for the author sort from that walk's jump buckets (the first
--- page's `buckets` say where each letter starts). Title letters are computed from the title itself:
--- punctuation-led titles sort in among the letters, so ranges would get them wrong.
function Writer:setLetters(sort, buckets)
    local rank_col, letter_col = sort .. "_rank", "letter_" .. sort
    for i, bucket in ipairs(buckets or {}) do
        local from, upto = tonumber(bucket.index), buckets[i + 1] and tonumber(buckets[i + 1].index) or nil
        if from then
            local sql = string.format("UPDATE books SET %s = ? WHERE %s >= %d", letter_col, rank_col, from)
            if upto then sql = sql .. string.format(" AND %s < %d", rank_col, upto) end
            self.conn:prepare(sql):bind(str(bucket.key) or "#"):step()
        end
    end
end

--- Adds a page of a Series / Authors / shelf list (entries as the server sent them).
function Writer:addEntries(section, first_rank, entries)
    local insert = self.conn:prepare("INSERT OR REPLACE INTO entries (section, rank, name_folded, letter, blob) VALUES (?, ?, ?, ?, ?)")
    for i, entry in ipairs(entries) do
        insert:reset():bind(section, first_rank + i - 1, Text.fold(str(entry.title) or str(entry.id)),
            str(entry.letter) or "#", enc(entry)):step()
    end
    insert:close()
end

function Writer:setMeta(key, value)
    self.conn:prepare("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)"):bind(key, tostring(value)):step()
end

--- Swaps the finished file in. Returns true, or false and a reason (the old catalog stays).
function Writer:finish(meta)
    self:setMeta("schema", Store.SCHEMA_VERSION)
    for key, value in pairs(meta or {}) do self:setMeta(key, value) end
    self.conn:close()
    self.conn = nil
    local ok, err = os.rename(Store.newPath(), Store.path())
    if not ok then
        logger.warn("[enhancer] catalog: couldn't put the new catalog in place:", err)
        return false, err
    end
    return true
end

--- Throws the unfinished file away.
function Writer:abort()
    if self.conn then pcall(self.conn.close, self.conn) end
    self.conn = nil
    os.remove(Store.newPath())
end

--- Writes fresh read status and progress for books already in the catalog (the sync's progress refresh).
--- Opens the file read-write for the moment; close any reader first. Returns how many books changed.
function Store.updateProgress(items)
    if lfs.attributes(Store.path(), "mode") ~= "file" then return 0 end
    local ok, conn = pcall(SQ3.open, Store.path(), "rw")
    if not ok then return 0 end
    local changed = 0
    local update = conn:prepare("UPDATE books SET blob = ?, read_bucket = ?, last_read_at = ? WHERE id = ?")
    conn:exec("BEGIN")
    for _i, item in ipairs(items) do
        local id = num(item.id)
        if id then
            update:reset():bind(enc(item), Plan.readBucket(str(item.readStatus)), str(item.lastReadAt), id):step()
            changed = changed + (tonumber(conn:rowexec("SELECT changes()")) or 0)
        end
    end
    conn:exec("COMMIT")
    update:close()
    conn:close()
    return changed
end

--- Sets one book's read status in the copy (an offline change): its blob and its read bucket. Returns true if the
--- book was found.
function Store.setReadStatus(book_id, status)
    if lfs.attributes(Store.path(), "mode") ~= "file" then return false end
    local ok, conn = pcall(SQ3.open, Store.path(), "rw")
    if not ok then return false end
    local row = conn:prepare("SELECT blob FROM books WHERE id = ?"):bind(tonumber(book_id)):step()
    local found = false
    if row then
        local good, item = pcall(dec, row[1])
        if good and type(item) == "table" then
            item.readStatus = status
            conn:prepare("UPDATE books SET blob = ?, read_bucket = ? WHERE id = ?"):bind(enc(item), Plan.readBucket(status), tonumber(book_id)):step()
            found = true
        end
    end
    conn:close()
    return found
end

-- ================================================================ reader
local Reader = {}
Reader.__index = Reader

local function likeEscaped(s) return (s:gsub("[\\%%_]", "\\%0")) end

--- The reader, or nil if there is no catalog (or it is from another schema version).
function Store.open()
    if lfs.attributes(Store.path(), "mode") ~= "file" then return nil end
    local ok, conn = pcall(SQ3.open, Store.path(), "ro")
    if not ok then
        logger.warn("[enhancer] catalog: can't open:", conn)
        return nil
    end
    local reader = setmetatable({ conn = conn }, Reader)
    if reader:meta("schema") ~= tostring(Store.SCHEMA_VERSION) then
        reader:close()
        return nil
    end
    return reader
end

function Reader:close()
    if self.conn then pcall(self.conn.close, self.conn) end
    self.conn = nil
end

function Reader:meta(key)
    local row = self.conn:prepare("SELECT value FROM meta WHERE key = ?"):bind(key):step()
    return row and row[1] or nil
end

--- Every book's id and updatedAt, newest-changed first: { { id =, updatedAt = }, ... } (for the details fill).
function Reader:versions()
    local out = {}
    local stmt = self.conn:prepare("SELECT id, updated_at FROM books ORDER BY updated_at DESC, id")
    local row = stmt:step()
    while row do
        out[#out + 1] = { id = tonumber(row[1]), updatedAt = row[2] }
        row = stmt:step()
    end
    stmt:close()
    return out
end

local function scalar(conn, sql, params)
    local stmt = conn:prepare(sql)
    for i, v in ipairs(params or {}) do stmt:bind1(i, v) end
    local row = stmt:step()
    stmt:close()
    return row and tonumber(row[1]) or 0
end

local function each(conn, sql, params, fn)
    local stmt = conn:prepare(sql)
    for i, v in ipairs(params or {}) do stmt:bind1(i, v) end
    while true do
        local row = stmt:step()
        if not row then break end
        fn(row)
    end
    stmt:close()
end

-- WHERE for a books spec's filters. Numbers go into the SQL text (they are validated numbers); strings
-- are bound.
local function booksWhere(filters, skip_read)
    local parts, params = {}, {}
    if filters.series_id then parts[#parts + 1] = string.format("series_id = %d", filters.series_id) end
    if filters.series_name then parts[#parts + 1] = "series_name = ?"; params[#params + 1] = filters.series_name end
    if filters.author then
        parts[#parts + 1] = "id IN (SELECT book_id FROM book_authors WHERE name = ?)"
        params[#params + 1] = filters.author
    end
    if filters.read and not skip_read then parts[#parts + 1] = "read_bucket = ?"; params[#params + 1] = filters.read end
    if filters.format then
        parts[#parts + 1] = "formats LIKE ? ESCAPE '\\'"
        params[#params + 1] = "%," .. likeEscaped(filters.format) .. ",%"
    end
    if filters.ids then
        local list = {}
        for _i, id in ipairs(filters.ids) do list[#list + 1] = string.format("%d", id) end
        parts[#parts + 1] = "id IN (" .. (#list > 0 and table.concat(list, ",") or "0") .. ")"
    end
    if filters.q then
        parts[#parts + 1] = "search_text LIKE ? ESCAPE '\\'"
        params[#params + 1] = Text.containsPattern(filters.q)
    end
    return #parts > 0 and (" WHERE " .. table.concat(parts, " AND ")) or "", params
end

-- The column that orders a rank-based sort in a direction (descending author and series have their own).
local function rankColumnFor(spec)
    if spec.sort == "title" then return "title_rank", spec.desc and "DESC" or "ASC" end
    if spec.desc then return spec.sort .. "_rank_desc", "ASC" end
    return spec.sort .. "_rank", "ASC"
end
local RANKED = { title = true, author = true, series = true }
local DATE_COL = { recently_added = "added_at", recently_updated = "updated_at", recently_read = "last_read_at" }

local function booksOrder(spec)
    if RANKED[spec.sort] then
        local col, dir = rankColumnFor(spec)
        return col .. " " .. dir
    end
    local col = DATE_COL[spec.sort]
    -- NULLs last in either direction, as the server orders; then the book id.
    return string.format("(%s IS NULL) ASC, %s %s, id ASC", col, col, spec.desc and "DESC" or "ASC")
end

--- The page for a books spec: items (decoded, in order) and the size of the whole filtered set.
function Reader:books(spec)
    local where, params = booksWhere(spec.filters)
    local total = scalar(self.conn, "SELECT COUNT(*) FROM books" .. where, params)
    local items = {}
    each(self.conn, string.format("SELECT blob FROM books%s ORDER BY %s LIMIT %d OFFSET %d",
        where, booksOrder(spec), spec.size, spec.offset), params, function(row) items[#items + 1] = dec(row[1]) end)
    return items, total
end

--- Where each A-Z letter starts in the filtered, sorted set (title or author sort).
function Reader:buckets(spec)
    local letter_col = "letter_" .. spec.sort
    local where, params = booksWhere(spec.filters)
    local rank_col, dir = rankColumnFor(spec)
    local out = {}
    each(self.conn, string.format([[SELECT letter, MIN(rn) FROM (
        SELECT COALESCE(%s, '#') AS letter, ROW_NUMBER() OVER (ORDER BY %s %s) - 1 AS rn FROM books%s)
        GROUP BY letter ORDER BY MIN(rn)]], letter_col, rank_col, dir, where),
        params, function(row) out[#out + 1] = { key = row[1], index = tonumber(row[2]) } end)
    return out
end

--- { total =, reading =, finished = } over the books of a spec, ignoring its read-status filter.
function Reader:counts(spec)
    local where, params = booksWhere(spec.filters, true)
    local row = self.conn:prepare("SELECT COUNT(*), SUM(read_bucket = 'reading'), SUM(read_bucket = 'finished') FROM books" .. where)
    for i, v in ipairs(params) do row:bind1(i, v) end
    local r = row:step()
    row:close()
    return { total = tonumber(r and r[1]) or 0, reading = tonumber(r and r[2]) or 0, finished = tonumber(r and r[3]) or 0 }
end

--- A Series / Authors list page: entries, the size of the (searched) list, and its A-Z jump offsets.
function Reader:entries(spec)
    local where, params = " WHERE section = ?", { spec.section }
    if spec.q then
        where = where .. " AND name_folded LIKE ? ESCAPE '\\'"
        params[#params + 1] = Text.containsPattern(spec.q)
    end
    local dir = spec.desc and "DESC" or "ASC"
    local total = scalar(self.conn, "SELECT COUNT(*) FROM entries" .. where, params)
    local entries, buckets = {}, {}
    each(self.conn, string.format("SELECT blob FROM entries%s ORDER BY rank %s LIMIT %d OFFSET %d", where, dir, spec.size, spec.offset),
        params, function(row) entries[#entries + 1] = dec(row[1]) end)
    each(self.conn, string.format([[SELECT letter, MIN(rn) FROM (
        SELECT COALESCE(letter, '#') AS letter, ROW_NUMBER() OVER (ORDER BY rank %s) - 1 AS rn FROM entries%s)
        GROUP BY letter ORDER BY MIN(rn)]], dir, where), params,
        function(row) buckets[#buckets + 1] = { key = row[1], index = tonumber(row[2]) } end)
    return entries, total, buckets
end

--- All entries of a shelf list (libraries, collections, smart-scopes), in order; nil if none were stored.
function Reader:shelf(section)
    local out = {}
    each(self.conn, "SELECT blob FROM entries WHERE section = ? ORDER BY rank", { section },
        function(row) out[#out + 1] = dec(row[1]) end)
    return out
end

return Store
