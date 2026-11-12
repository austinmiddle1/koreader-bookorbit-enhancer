--[[--
Talks to BookOrbit's web API for book requests (spec: docs/spec/book-requests.md). The plugin's own sync
credentials only reach /koreader/plugin/*, so this signs in separately: the password is typed once, sent to
/auth/login as a "native" client, and never kept; the access and refresh tokens are, per server, in the plugin's
settings. Nothing here logs a password, a token or a login body.

Every call runs in a BookOrbit subprocess (client:runInSubprocess), from a Trapper-wrapped context, and reuses
BookOrbit's own HTTP code (client:requestBlocking) with a Bearer header. One call at a time. The Kobo's clock is
not trusted, so a 401 (not an expiry time) triggers one refresh and one retry; refreshed tokens are saved the
moment the refresh returns. A refresh the server refuses signs the account out.
--]]
local Config = require("enhancer_config")
local Plan = require("enhancer_requests_plan")
local logger = require("logger")

local Api = { busy = false }

local DEVICE_LABEL = "Kobo (Enhancer)"

-- ---------------------------------------------------------------- stored session
local function accounts()
    local s = Config.store(G_reader_settings)
    s.requests = type(s.requests) == "table" and s.requests or {}
    return s.requests
end

--- The saved session for this client's server: { username =, access =, refresh = } or nil.
function Api.session(client)
    local rec = accounts()[tostring(client.server_url)]
    if type(rec) == "table" and type(rec.refresh) == "string" and rec.refresh ~= "" then return rec end
    return nil
end

function Api.signedIn(client) return Api.session(client) ~= nil end

--- The username last signed in with on this server (kept after a sign-out, to prefill the next sign-in).
function Api.username(client)
    local rec = accounts()[tostring(client.server_url)]
    return type(rec) == "table" and rec.username or nil
end

local function save(client, rec)
    accounts()[tostring(client.server_url)] = rec
    pcall(function() G_reader_settings:flush() end)
end

local function forgetTokens(client)
    local rec = accounts()[tostring(client.server_url)]
    save(client, { username = type(rec) == "table" and rec.username or nil })
end

local function scrub(value)
    local rapidjson = require("rapidjson")
    if value == rapidjson.null then return nil end
    if type(value) == "table" then
        for key, item in pairs(value) do
            if item == rapidjson.null then value[key] = nil else scrub(item) end
        end
    end
    return value
end

-- ---------------------------------------------------------------- one request in a subprocess
-- fn returns (body, err, errbody) like BookOrbit's own requests.
local function run(client, fn)
    local completed, result = client:runInSubprocess(fn)
    if not completed then return nil, "cancelled" end
    if not result then return nil, "failed" end
    return result.body, result.err, result.errbody
end

local function tokensOf(body)
    if type(body) == "table" and type(body.accessToken) == "string" and type(body.refreshToken) == "string" then
        return body.accessToken, body.refreshToken
    end
    return nil
end

-- ---------------------------------------------------------------- sign in and out
--- Signs in (a person typed the password). Returns true, or nil and why: 401 wrong name or password, 429
--- throttled, 403 not allowed, or a transport error. Never retries.
function Api.login(client, username, password)
    if Api.busy then return nil, "busy" end
    Api.busy = true
    local ok, body, err = pcall(run, client, function()
        return client:requestBlocking("POST", "/auth/login",
            { username = username, password = password, clientKind = "native", deviceLabel = DEVICE_LABEL })
    end)
    Api.busy = false
    if not ok then return nil, "failed" end
    if not body then return nil, err end
    local access, refresh = tokensOf(body)
    if not access then return nil, "no_tokens" end
    save(client, { username = username, access = access, refresh = refresh })
    logger.info("[enhancer] requests: signed in to BookOrbit's web API")
    return true
end

--- Ends the session on the server (best effort; skipped when `local_only`, e.g. no Wi-Fi) and forgets the tokens.
function Api.logout(client, local_only)
    local rec = Api.session(client)
    if rec and not local_only and not Api.busy then
        Api.busy = true
        pcall(run, client, function() return client:requestBlocking("POST", "/auth/logout", { refreshToken = rec.refresh }) end)
        Api.busy = false
    end
    forgetTokens(client)
    logger.info("[enhancer] requests: signed out")
end

-- A new access token from the refresh token, in its own short call. true, or nil and why ("signed_out" when the
-- server refuses it: the password has to be typed again).
local function refresh(client)
    local rec = Api.session(client)
    if not rec then return nil, "signed_out" end
    local body, err = run(client, function()
        return client:requestBlocking("POST", "/auth/refresh", { refreshToken = rec.refresh })
    end)
    local access, new_refresh = tokensOf(body)
    if access then
        rec.access, rec.refresh = access, new_refresh
        save(client, rec)
        return true
    end
    if err == 401 or err == 403 then
        forgetTokens(client)
        logger.warn("[enhancer] requests: the server refused the session, signed out")
        return nil, "signed_out"
    end
    return nil, err or "failed"
end

-- Runs `attempt(access_token)` (in a subprocess: it returns body, err, errbody); on a 401 refreshes once and tries
-- again. One call at a time.
local function authed(client, attempt, what)
    if Api.busy then return nil, "busy" end
    if not Api.signedIn(client) then return nil, "signed_out" end
    Api.busy = true
    local ok, body, err, errbody = pcall(function()
        local rec = Api.session(client)
        if not rec.access then
            local fine, why = refresh(client)
            if not fine then return nil, why end
            rec = Api.session(client)
        end
        local b, e, eb = run(client, function() return attempt(rec.access) end)
        if not b and e == 401 then
            local fine, why = refresh(client)
            if not fine then return nil, why end
            rec = Api.session(client)
            b, e, eb = run(client, function() return attempt(rec.access) end)
        end
        if not b then logger.warn("[enhancer] requests:", what or "call", "failed:", tostring(e)) end
        return b, e, eb
    end)
    Api.busy = false
    if not ok then
        logger.err("[enhancer] requests: call failed:", body)
        return nil, "failed"
    end
    return body, err, errbody
end

--- A JSON call to a web API path ("/book-requests", ...); body optional. Returns body, or nil, err (a number for an
--- HTTP status, a string otherwise), errbody.
function Api.call(client, method, path, body)
    return authed(client, function(access)
        return client:requestBlocking(method, path, body, { authorization = "Bearer " .. access })
    end, method .. " " .. (path:match("^[^?]*")))
end

--- GET with a query table.
function Api.get(client, path, params)
    return Api.call(client, "GET", client:query(path, params))
end

-- ---------------------------------------------------------------- search
--- Searches the metadata providers for ebooks matching `text` (the server streams events until every provider has
--- answered). Returns a list of distinct candidates, or nil, err.
function Api.search(client, text, limit)
    local path = client:query("/metadata-fetch/stream", { title = text, mediaKind = "ebook", resultsPerProvider = 4 })
    local result, err, errbody = authed(client, function(access)
        local http = require("socket.http")
        local ltn12 = require("ltn12")
        local socket = require("socket")
        local socketutil = require("socketutil")
        local rapidjson = require("rapidjson")
        local sink = {}
        local saved_proxy = http.PROXY
        http.PROXY = nil
        socketutil:set_timeout(15, 90)
        local fine, code = pcall(function()
            return socket.skip(1, http.request({
                url = client.server_url .. path, method = "GET", redirect = false,
                headers = { accept = "text/event-stream", authorization = "Bearer " .. access },
                sink = ltn12.sink.table(sink),
            }))
        end)
        socketutil:reset_timeout()
        http.PROXY = saved_proxy
        if not fine then return nil, "network_error" end
        if type(code) ~= "number" then return nil, tostring(code or "network_error") end
        if code ~= 200 then return nil, code end
        local events = Plan.parseSse(table.concat(sink))
        local candidates = Plan.candidates(events, function(data) return rapidjson.decode(data) end, limit or 15)
        for _i, candidate in ipairs(candidates) do scrub(candidate) end
        return { candidates = candidates }
    end, "search")
    if not result then return nil, err, errbody end
    return result.candidates or {}
end

--- What went wrong, in words for a person (err and errbody as returned above). A server's own message is added.
function Api.errorText(err, errbody)
    local _ = require("gettext")
    if err == "signed_out" then return _("Sign in to book requests first.") end
    if err == 401 then return _("Wrong username or password.") end
    if err == 403 then return _("This account isn't allowed to request books.") end
    if err == 429 then return _("Too many attempts. Wait a minute and try again.") end
    if err == "busy" then return _("Another request is still running.") end
    if err == "cancelled" then return _("Cancelled.") end
    if type(err) == "number" then
        local why = type(errbody) == "table" and errbody.message
        if type(why) == "table" then why = why[1] end
        local text = require("ffi/util").template(_("The server said %1."), err)
        if type(why) == "string" and why ~= "" then text = text .. " " .. why:sub(1, 160) end
        return text
    end
    return _("Couldn't reach the server.")
end

-- ---------------------------------------------------------------- covers
-- Search results and requests carry a cover address on some provider's site. Saved on the device so the lists can
-- draw them; fetched without any sign-in header (a provider's site must never see our token).
local MAX_COVERS = 120
local MAX_COVER_BYTES = 2 * 1024 * 1024

function Api.coverDir()
    return require("datastorage"):getDataDir() .. "/cache/enhancer/request-covers"
end

--- Where a cover address is (or will be) saved.
function Api.coverPath(url)
    return Api.coverDir() .. "/" .. require("ffi/sha2").md5(url) .. ".img"
end

--- The saved cover for an address, or nil if it hasn't been fetched.
function Api.coverFile(url)
    if type(url) ~= "string" or not url:match("^https?://") then return nil end
    local path = Api.coverPath(url)
    return require("libs/libkoreader-lfs").attributes(path, "mode") == "file" and path or nil
end

--- Fetches the covers not saved yet (in one subprocess; a slow or broken address is skipped). Returns how many arrived.
function Api.fetchCovers(client, urls)
    local lfs = require("libs/libkoreader-lfs")
    local todo, seen = {}, {}
    for _i, url in ipairs(urls) do
        if type(url) == "string" and url:match("^https?://") and not seen[url] and not Api.coverFile(url) then
            seen[url] = true
            todo[#todo + 1] = { url = url, path = Api.coverPath(url) }
        end
    end
    if #todo == 0 then return 0 end
    require("util").makePath(Api.coverDir())
    local result = run(client, function()
        local http = require("socket.http")
        local ltn12 = require("ltn12")
        local socket = require("socket")
        local socketutil = require("socketutil")
        local got = 0
        for _i, job in ipairs(todo) do
            local tmp = job.path .. ".part"
            local file = io.open(tmp, "wb")
            if file then
                local saved_proxy = http.PROXY
                http.PROXY = nil
                socketutil:set_timeout(6, 12)
                local fine, code = pcall(function()
                    return socket.skip(1, http.request({ url = job.url, method = "GET", sink = ltn12.sink.file(file) }))
                end)
                socketutil:reset_timeout()
                http.PROXY = saved_proxy
                local size = lfs.attributes(tmp, "size") or 0
                if fine and code == 200 and size > 0 and size <= MAX_COVER_BYTES then
                    os.rename(tmp, job.path)
                    got = got + 1
                else
                    os.remove(tmp)
                end
            end
        end
        return { got = got }
    end)
    -- Keep the folder small: the oldest go first.
    pcall(function()
        local files = {}
        for name in lfs.dir(Api.coverDir()) do
            local path = Api.coverDir() .. "/" .. name
            if name:match("%.img$") then files[#files + 1] = { path = path, at = lfs.attributes(path, "modification") or 0 } end
        end
        if #files > MAX_COVERS then
            table.sort(files, function(a, b) return a.at < b.at end)
            for i = 1, #files - MAX_COVERS do os.remove(files[i].path) end
        end
    end)
    return type(result) == "table" and result.got or 0
end

return Api
