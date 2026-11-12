--[[--
The pure parts of the details store (spec: docs/spec/book-details-and-queue.md): what is kept of a book's
page, and which books need fetching. Plain tables in, unit tested with busted (tests/details_plan_spec.lua).
--]]
local Plan = {}

-- The page's own fields. Anything not listed (URLs; the similar-books list is kept as ids, see below) is dropped.
local KEEP = {
    "id", "title", "subtitle", "authors", "seriesId", "seriesName", "seriesIndex", "seriesMembers",
    "progressPercentage", "lastReadAt", "readStatus", "formats", "hasCover", "thumbnailUrl", "detailUrl",
    "addedAt", "updatedAt", "description", "publisher", "publishedDate", "publishedYear", "language",
    "isbn10", "isbn13", "libraryId", "libraryName", "rating", "pageCount", "collections", "genres", "tags",
    "progress", "isAudiobook", "isComic",
}

-- A file's identity and size; its download URL, selection token and delivery record are per request.
local KEEP_FILE = {
    "id", "format", "role", "downloadVariant", "sizeBytes", "sourceSizeBytes", "contentVersion", "fileHash",
    "devicePath", "sourceMediaOverlayAvailable", "narrationPlaybackAvailable",
}

local function pick(source, keys)
    local out = {}
    for _i, key in ipairs(keys) do
        if source[key] ~= nil then out[key] = source[key] end
    end
    return out
end

Plan.SIMILAR_MAX = 12

--- The ids of the "similar" shelf of a detail body (the server sends whole books; only their ids are kept, the
--- books themselves come from the library copy). Always a list, empty when there is none: its presence says the page
--- was stored by a version that keeps them.
function Plan.similarIds(detail)
    local ids = {}
    for _i, section in ipairs(type(detail.relatedSections) == "table" and detail.relatedSections or {}) do
        if type(section) == "table" and section.id == "similar" and type(section.books) == "table" then
            for _j, book in ipairs(section.books) do
                if type(book) == "table" and type(book.id) == "number" and book.id ~= detail.id and #ids < Plan.SIMILAR_MAX then
                    ids[#ids + 1] = book.id
                end
            end
        end
    end
    return ids
end

--- The similar shelf as books for the page: `items` (the library copy's answer for those ids, any order) put in the
--- stored order, books the library copy doesn't have left out.
function Plan.similarBooks(ids, items)
    local by_id = {}
    for _i, item in ipairs(items or {}) do by_id[item.id] = item end
    local out = {}
    for _i, id in ipairs(ids or {}) do
        if by_id[id] then out[#out + 1] = by_id[id] end
    end
    return out
end

--- What is stored of a detail body (a new table; the argument is not changed).
function Plan.strip(detail)
    local out = pick(detail, KEEP)
    out.similarIds = Plan.similarIds(detail)
    out.files = {}
    for _i, file in ipairs(type(detail.files) == "table" and detail.files or {}) do
        out.files[#out.files + 1] = pick(file, KEEP_FILE)
    end
    return out
end

--- Ids to fetch: books the store doesn't have, or has with another updatedAt. books: { { id =, updatedAt = }, ... }
--- in the order they should be fetched; have: id -> stored updatedAt. At most `limit` (nil: all).
function Plan.pending(books, have, limit)
    local out = {}
    for _i, book in ipairs(books) do
        if have[book.id] ~= book.updatedAt then
            out[#out + 1] = book.id
            if limit and #out >= limit then break end
        end
    end
    return out
end

return Plan
