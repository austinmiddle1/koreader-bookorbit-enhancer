package.path = "plugins/bookorbit_enhancer.koplugin/?.lua;" .. package.path
local Plan = require("enhancer_requests_plan")

-- A tiny decoder for the tests: "k=v;k=v" into a table.
local function decode(text)
    local t = {}
    for k, v in text:gmatch("([%w]+)=([^;]*)") do t[k] = tonumber(v) or v end
    return t
end

describe("requests plan", function()
    it("words the eleven statuses and shows download progress", function()
        assert.are.equal("Waiting for approval", Plan.statusLabel("pending"))
        assert.are.equal("Downloading 42%", Plan.statusLabel("downloading", 42.7))
        assert.are.equal("Downloading", Plan.statusLabel("downloading", 0))
        assert.are.equal("Available", Plan.statusLabel("available"))
        assert.are.equal("mystery", Plan.statusLabel("mystery"))
        for _i, s in ipairs({ "pending", "approved", "rejected", "cancelled", "searching", "grabbed", "downloading", "importing", "needs_review", "available", "failed" }) do
            assert.is_not_nil(Plan.statusIcon(s))
            assert.are_not.equal("mystery", Plan.statusLabel(s))
        end
    end)

    it("knows which requests are still open", function()
        assert.is_true(Plan.isOpen("pending"))
        assert.is_true(Plan.isOpen("downloading"))
        assert.is_true(Plan.isOpen("needs_review"))
        assert.is_false(Plan.isOpen("available"))
        assert.is_false(Plan.isOpen("failed"))
        assert.is_false(Plan.isOpen("cancelled"))
        assert.is_false(Plan.isOpen("unknown"))
    end)

    it("parses server-sent events", function()
        local text = "event: provider-status\ndata: {\"a\":1}\n\ndata: {\"title\":\"X\"}\n\n: keep-alive\n\ndata: line1\ndata: line2\n\n"
        local events = Plan.parseSse(text)
        assert.are.equal(3, #events)
        assert.are.equal("provider-status", events[1].event)
        assert.are.equal("{\"title\":\"X\"}", events[2].data)
        assert.is_nil(events[2].event)
        assert.are.equal("line1\nline2", events[3].data)
    end)

    it("parses CRLF streams and a last event with no blank line", function()
        local events = Plan.parseSse("data: a\r\n\r\ndata: b")
        assert.are.equal(2, #events)
        assert.are.equal("a", events[1].data)
        assert.are.equal("b", events[2].data)
        assert.are.same({}, Plan.parseSse(""))
        assert.are.same({}, Plan.parseSse(nil))
    end)

    it("keeps distinct books, drops status events and untitled results, and shows a work once", function()
        local events = Plan.parseSse(table.concat({
            "event: provider-status\ndata: state=done\n\n",
            "data: title=Dune;provider=a;providerId=1\n\n",
            "data: title=Dune;provider=b;providerId=2;coverUrl=http://c;isbn13=9\n\n",
            "data: provider=c;providerId=3\n\n",
            "data: title=Emma;provider=a;providerId=4\n\n",
        }))
        local out = Plan.candidates(events, decode)
        assert.are.equal(2, #out)
        assert.are.equal("Dune", out[1].title)
        assert.are.equal("2", tostring(out[1].providerId))  -- the richer record won
        assert.are.equal("Emma", out[2].title)
        assert.are.equal(1, #Plan.candidates(events, decode, 1))
    end)

    it("skips events that are not valid JSON", function()
        local events = Plan.parseSse("data: boom\n\ndata: title=Ok\n\n")
        local out = Plan.candidates(events, function(t) if t == "boom" then error("bad") end return decode(t) end)
        assert.are.equal(1, #out)
    end)

    it("builds a request payload with only the fields the server accepts", function()
        local body = Plan.payload({
            title = "  Dune ", subtitle = "", authors = { "Frank Herbert", " " }, provider = "hardcover", providerId = "12",
            isbn13 = "9780441172719", isbn10 = nil, seriesName = "Dune", seriesIndex = 1, publishedYear = 1965,
            language = "en", coverUrl = "https://x/y.jpg", description = "long", genres = { "x" }, pageCount = 3,
        }, "ebook")
        assert.are.equal("Dune", body.title)
        assert.are.equal("ebook", body.mediaKind)
        assert.are.same({ "Frank Herbert" }, body.authors)
        assert.are.equal("hardcover", body.providerKey)
        assert.are.equal("12", body.providerId)
        assert.are.equal(1, body.seriesIndex)
        assert.is_nil(body.subtitle)
        assert.is_nil(body.description)
        assert.is_nil(body.genres)
        assert.is_nil(body.metadataSources)
        assert.are.equal("https://x/y.jpg", body.coverUrl)
    end)

    it("accepts a whole-number series position sent as a string", function()
        assert.are.equal(2, Plan.payload({ title = "T", seriesIndex = "2" }).seriesIndex)
        assert.is_nil(Plan.payload({ title = "T", seriesIndex = "2.5" }).seriesIndex)
        assert.is_nil(Plan.payload({ title = "T", seriesIndex = "two" }).seriesIndex)
    end)

    it("leaves out values the server would refuse", function()
        local body = Plan.payload({ title = "T", seriesIndex = 1.5, publishedYear = 20000, coverUrl = "ftp://x", authors = {}, provider = "p", providerId = "1" })
        assert.is_nil(body.seriesIndex)
        assert.is_nil(body.publishedYear)
        assert.is_nil(body.coverUrl)
        assert.is_nil(body.authors)  -- no empty arrays
        assert.are.equal("ebook", body.mediaKind)
    end)

    it("builds availability queries and result lines", function()
        local q = Plan.availabilityQuery({ title = "Dune", authors = { "Frank Herbert" }, provider = "h", providerId = "1" })
        assert.are.equal("Dune", q.title)
        assert.are.equal("Frank Herbert", q.author)
        assert.are.equal("ebook", q.mediaKind)
        assert.are.equal("Frank Herbert · 1965 · Dune", Plan.candidateLine({ authors = { "Frank Herbert" }, publishedYear = 1965, seriesName = "Dune" }))
    end)
end)

describe("requests plan: fulfilled requests", function()
    local function item(id, status, book, kind, user)
        return { id = id, status = status, mediaKind = kind or "ebook", matchedBookId = book, title = "T" .. id,
            authors = { "A" }, requesterUsername = user }
    end

    it("queues an available ebook request that matched a library book", function()
        local queue, mark = Plan.fulfilled({ item(1, "available", 40) }, {}, false)
        assert.are.equal(1, #queue)
        assert.are.equal(40, queue[1].book)
        assert.are.same({ "1" }, mark)
    end)

    it("ignores open, audiobook and unmatched requests", function()
        local queue = Plan.fulfilled({ item(1, "downloading", 40), item(2, "available", 41, "audiobook"), item(3, "available", nil) }, {}, false)
        assert.are.same({}, queue)
    end)

    it("deals with a request only once", function()
        local queue, mark = Plan.fulfilled({ item(1, "available", 40) }, { ["1"] = true }, false)
        assert.are.same({}, queue)
        assert.are.same({}, mark)
    end)

    it("on the first look only notes what is already available", function()
        local queue, mark = Plan.fulfilled({ item(1, "available", 40), item(2, "available", 41) }, {}, true)
        assert.are.same({}, queue)
        assert.are.same({ "1", "2" }, mark)
    end)

    it("skips other people's requests when the user is known", function()
        local queue = Plan.fulfilled({ item(1, "available", 40, "ebook", "someone"), item(2, "available", 41, "ebook", "me") }, {}, false, "me")
        assert.are.equal(1, #queue)
        assert.are.equal(41, queue[1].book)
    end)
end)
