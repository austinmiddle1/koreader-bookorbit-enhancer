--[[--
The pure parts of the details store (spec: docs/spec/book-details-and-queue.md): what is kept of a book's
page, and which books need fetching. Plain tables in, unit tested with busted (tests/details_plan_spec.lua).
--]]
local Plan = {}

-- The page's own fields. Anything not listed (the similar-books list, URLs) is dropped.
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

--- What is stored of a detail body (a new table; the argument is not changed).
function Plan.strip(detail)
    local out = pick(detail, KEEP)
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
