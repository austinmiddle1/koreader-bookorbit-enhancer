--[[--
Dev-only input injection for the emulator. XWayland drops xdotool's synthetic
clicks, so scripts/tap.sh writes commands to a file and we replay them as
KOReader gestures. Only active when BOE_DEV_INPUT is set (emu.sh does this);
never runs on the device.

Command file: one command per line, e.g. "tap 100 260", "hold 100 260",
"swipe 300 400 west" (direction: north/south/east/west), "text Some words" (types into the
dialog on top), "catalog sync|syncquick|compare" (the local catalog's dev commands), "shot /abs/path.png"
(saves KOReader's framebuffer; window captures from XWayland can be stale).
--]]
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

local DevInput = { started = false }

local POLL_S = 0.2

local function dispatch(line)
    local shot_path = line:match("^shot%s+(%S+)")
    if shot_path then
        UIManager:forceRePaint()  -- flush pending paints first
        require("device").screen:shot(shot_path)
        return
    end
    local verb = line:match("^catalog%s+(%a+)")
    if verb then
        require("enhancer_catalog_dev").run(verb)
        return
    end
    local cycle = line:match("^cycle%s*(%a*)")
    if cycle then
        -- Emulator only: run the background sync now ("cycle") or "Download everything" ("cycle all").
        local d = require("enhancer_wifisync").syncNow(cycle == "all")
        logger.info("[enhancer] devinput: sync cycle", cycle, d and d.action or d, d and d.reason or "")
        return
    end
    local server = line:match("^server%s+(%a+)")
    if server then
        -- Emulator only: the open catalog's client fails every request the way an unreachable server
        -- does ("server dead"), and works again ("server live"). Instance fields shadow the class's methods.
        local bo = require("enhancer_wifisync").ui and require("enhancer_wifisync").ui.bookorbit
        local client = bo and bo.catalog_browser and bo.catalog_browser.client
        if client then
            for _i, name in ipairs({ "catalogBooks", "catalogSection", "getPluginVersion", "getDashboard", "catalogBook" }) do
                client[name] = server == "dead" and function() return nil, "connection refused" end or nil
            end
        end
        logger.info("[enhancer] devinput: server", server, client and "" or "(no open catalog)")
        return
    end
    local req = line:match("^req%s+(.+)$")
    if req then
        -- Emulator only: run a book-request call as the signed-in web user and log what came back (counts, not data).
        local bo = require("enhancer_wifisync").ui and require("enhancer_wifisync").ui.bookorbit
        local catalog = bo and bo.catalog_browser
        if catalog then
            require("ui/trapper"):wrap(function()
                local Api = require("enhancer_requests_api")
                if req:match("^show ") then
                    require("enhancer_requests_page").runSearch(bo, catalog, req:gsub("^show%s+", ""))
                elseif req == "mineui" then
                    require("enhancer_requests_page").openMine(bo, catalog)
                elseif req == "mine" then
                    local body, err = Api.get(catalog.client, "/book-requests", { limit = 50, sortBy = "createdAt", sortDir = "desc" })
                    logger.info("[enhancer] devinput: req mine", body and ("items " .. #(body.items or {})) or ("error " .. tostring(err)))
                else
                    local found, err = Api.search(catalog.client, req:gsub("^search%s+", ""), 15)
                    logger.info("[enhancer] devinput: req search", found and ("candidates " .. #found) or ("error " .. tostring(err)))
                end
            end)
        end
        return
    end
    if line == "light" then
        -- Emulator only: what the Light gesture does.
        require("device"):showLightDialog()
        return
    end
    local pos_path, pos_percent = line:match("^setpos%s+(.-)%s+(%d+%.?%d*)$")
    if pos_path then
        -- Emulator only: open a book, go to a percentage, close it (KOReader writes its own progress file with the exact
        -- spot in the text). Used to turn the stock Kobo reader's whole percents into positions KOReader restores.
        local ReaderUI = require("apps/reader/readerui")
        logger.info("[enhancer] devinput: setpos", pos_path, pos_percent)
        ReaderUI:showReader(pos_path)
        UIManager:scheduleIn(8, function()
            local ui = ReaderUI.instance
            if not ui or not ui.rolling then logger.warn("[enhancer] devinput: setpos: no reader"); return end
            ui:handleEvent(Event:new("GotoPercent", tonumber(pos_percent)))
            UIManager:scheduleIn(2, function()
                logger.info("[enhancer] devinput: setpos done at", ui.rolling.xpointer)
                ui:onClose()
            end)
        end)
        return
    end
    local open_path = line:match("^openfile%s+(.+)$")
    if open_path then
        -- Emulator only: open a file in the reader.
        logger.info("[enhancer] devinput: openfile", open_path)
        require("apps/reader/readerui"):showReader(open_path)
        return
    end
    local book_id = line:match("^book%s+(%d+)")
    if book_id then
        -- Emulator only: open a book's page (BookOrbit's loadBookDetail).
        local bo = require("enhancer_wifisync").ui and require("enhancer_wifisync").ui.bookorbit
        local catalog = bo and bo.catalog_browser
        logger.info("[enhancer] devinput: book", book_id, catalog and "" or "(no open catalog)")
        if catalog then catalog:loadBookDetail(tonumber(book_id)) end
        return
    end
    if line:match("^ondevice") then
        -- Emulator only: what BookOrbit's on-device maps look like right now.
        local bo = require("enhancer_wifisync").ui and require("enhancer_wifisync").ui.bookorbit
        local c = bo and bo.catalog_browser
        local SM = require("bookorbit_state_manager")
        local n = 0
        for _k in pairs(c and c.on_device or {}) do n = n + 1 end
        local keys = {}
        for k, v in pairs(c and c.on_device or {}) do keys[#keys + 1] = type(k) .. ":" .. tostring(k) .. "=" .. type(v) end
        logger.info("[enhancer] ondevice: keys", table.concat(keys, ","), "path116", c and tostring(c:onDeviceBookPath({ id = 116 })))
        logger.info("[enhancer] ondevice: catalog", c and "yes" or "no", "on_device entries", n, "hasMaps", SM.hasOnDeviceMaps(),
            "generation", SM.generation(), "catalog gen", c and c.on_device_generation, "hydrating", c and c.on_device_hydrating,
            "failures", c and c.on_device_hydration_failures, "closed", c and c.catalog_closed)
        return
    end
    local net = line:match("^net%s+(%a+)")
    if net then
        -- Emulator only: pretend Wi-Fi is off ("net off"), on ("net force") or back to the real state ("net on").
        local NetworkMgr = require("ui/network/manager")
        if net == "off" or net == "force" then
            DevInput.real_is_connected = DevInput.real_is_connected or NetworkMgr.isConnected
            local answer = net == "force"
            NetworkMgr.isConnected = function() return answer end
        elseif DevInput.real_is_connected then
            NetworkMgr.isConnected = DevInput.real_is_connected
        end
        logger.info("[enhancer] devinput: network", net)
        return
    end
    local text = line:match("^text%s+(.+)$")
    if text then
        local top = UIManager:getTopmostVisibleWidget()
        if top and top.setInputText then top:setInputText(text) else logger.warn("[enhancer] devinput: no text box on top") end
        return
    end
    local drag_x, drag_y, drag_to = line:match("^drag%s+(%d+)%s+(%d+)%s+(%d+)")
    if drag_x then
        -- Emulator only: a finger dragged along a line (pan events, then the release), as scripts/tap.sh X Y drag X2.
        local x0, y0, x1 = tonumber(drag_x), tonumber(drag_y), tonumber(drag_to)
        local steps = 8
        logger.info("[enhancer] devinput: drag", x0, y0, "->", x1)
        for i = 0, steps do
            local pos = Geom:new{ x = math.floor(x0 + (x1 - x0) * i / steps), y = y0, w = 0, h = 0 }
            UIManager:sendEvent(Event:new("Gesture", { ges = "pan", pos = pos, relative = { x = x1 - x0, y = 0 }, direction = x1 >= x0 and "east" or "west", time = time.now() }))
        end
        UIManager:sendEvent(Event:new("Gesture", { ges = "pan_release", pos = Geom:new{ x = x1, y = y0, w = 0, h = 0 }, time = time.now() }))
        return
    end
    local cmd, x, y, dir = line:match("^(%a+)%s+(%d+)%s+(%d+)%s*(%a*)")
    if not cmd then
        logger.warn("[enhancer] devinput: bad command:", line)
        return
    end
    local pos = Geom:new{ x = tonumber(x), y = tonumber(y), w = 0, h = 0 }
    local ges = { ges = cmd, pos = pos, time = time.now() }
    if cmd == "swipe" then
        ges.direction = dir ~= "" and dir or "west"
        ges.distance = 200
        ges.multiswipe_directions = ges.direction
    elseif cmd ~= "tap" and cmd ~= "hold" and cmd ~= "double_tap" then
        logger.warn("[enhancer] devinput: unknown gesture:", cmd)
        return
    end
    logger.info("[enhancer] devinput:", cmd, x, y, dir)
    UIManager:sendEvent(Event:new("Gesture", ges))
    if cmd == "hold" then
        UIManager:sendEvent(Event:new("Gesture", { ges = "hold_release", pos = pos, time = time.now() }))
    end
end

function DevInput.poll(path)
    local f = io.open(path, "r")
    if f then
        local content = f:read("*a")
        f:close()
        os.remove(path)
        for line in content:gmatch("[^\n]+") do
            local ok, err = pcall(dispatch, line)
            if not ok then logger.err("[enhancer] devinput error:", err) end
        end
    end
    UIManager:scheduleIn(POLL_S, DevInput.poll, path)
end

function DevInput.start()
    local path = os.getenv("BOE_DEV_INPUT")
    if DevInput.started or not path or path == "" then return end
    DevInput.started = true  -- module is require()d, so this survives FM <-> Reader switches
    logger.info("[enhancer] devinput: watching", path)
    UIManager:scheduleIn(POLL_S, DevInput.poll, path)
end

return DevInput
