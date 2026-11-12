--[[--
Background Wi-Fi sync: every so often, quietly bring Wi-Fi up, let BookOrbit
sync, and take Wi-Fi down again. Never shows anything. Spec:
docs/spec/phase-1-wifi-sync-offline.md.

State lives in this module, not in the plugin instance: KOReader rebuilds the
plugin on every file manager <-> reader switch, but a cycle may span one.
--]]
local Device = require("device")
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local Config = require("enhancer_config")
local Plan = require("enhancer_cache_plan")
local Policy = require("enhancer_sync_policy")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local SETTINGS_KEY = "bookorbit_enhancer"
local CONNECT_SCRIPT_WAIT = 60  -- how long our connect script waits for the access point
local CONNECT_TIMEOUT = 75        -- our own cap on the whole attempt, a little longer than that
local SYNC_TIMEOUT = 5 * 60
local IDLE_POLL = 2
local PREFETCH_TIMEOUT = 10 * 60 -- the library copy and cover step's own cap, counted from when it starts (a walk cut short is thrown away)
local EVERYTHING_TIMEOUT = 2 * 60 * 60  -- ... and for "Download everything", which is asked for and watched
local IDLE_GRACE = 4
local FIRST_CHECK = 20  -- after startup or wake, let KOReader settle first

local WifiSync = {
    ui = nil,          -- current FileManager or ReaderUI
    asleep = false,
    cycle = nil,       -- the cycle in flight: { id, we_turned_on, wifi_was_on, started }
    cycle_seq = 0,
}

-- ------------------------------------------------------------- settings
local function settings()
    local s = G_reader_settings:readSetting(SETTINGS_KEY) or {}
    if s.bg_sync == nil then s.bg_sync = true end
    s.bg_sync_interval = s.bg_sync_interval or Policy.DEFAULT_INTERVAL
    s.bg_sync_failures = s.bg_sync_failures or 0
    return s
end

local function save(s)
    G_reader_settings:saveSetting(SETTINGS_KEY, s)
end

function WifiSync.settings() return settings() end

function WifiSync.setEnabled(on)
    local s = settings(); s.bg_sync = on; save(s)
    WifiSync.reschedule(on and 1 or nil)
end

function WifiSync.setInterval(seconds)
    local s = settings(); s.bg_sync_interval = seconds; save(s)
    WifiSync.reschedule(1)
end

-- ------------------------------------------------------------- radio
-- The silent path is the one KOReader itself uses when it restores Wi-Fi on
-- wake. turnOnWifi on Kobo goes through reconnectOrShowNetworkMenu, which
-- always shows "Scanning..." and "Connected to ...".
local function quietRadio()
    if Device:hasWifiRestore() and NetworkMgr.restoreWifiAsync and NetworkMgr.scheduleConnectivityCheck then
        return "restore"
    end
    if Device:isEmulator() then return "emulator" end
    return nil
end

local function bookorbit()
    local ui = WifiSync.ui
    local bo = ui and ui.bookorbit
    if bo and bo.isLoggedIn and bo:isLoggedIn() then return bo end
    return nil
end

local function battery()
    if not Device:hasBattery() then return nil, true end
    local ok, cap, charging = pcall(function()
        local p = Device:getPowerDevice()
        return p:getCapacity(), p:isCharging()
    end)
    if not ok then return nil, false end
    return cap, charging
end

-- ------------------------------------------------------------- the cycle
local function finish(cycle, ok, why)
    if WifiSync.cycle ~= cycle then return end
    WifiSync.cycle = nil
    cycle.cancelled = true  -- tells a running cover download to stop between batches
    UIManager:unschedule(WifiSync._connectTimeout)
    UIManager:unschedule(WifiSync._pollIdle)

    if cycle.we_turned_on then
        -- Only take down a radio we brought up. Known limit: if you start using
        -- Wi-Fi yourself during the cycle (under a minute), it goes off too.
        if not cycle.skip_disable then
            logger.info("[enhancer] wifisync: turning Wi-Fi back off")
            pcall(function() NetworkMgr:disableWifi() end)
        end
        -- The quiet connect sets wifi_was_on; left true, auto_restore_wifi
        -- would bring Wi-Fi back on every wake.
        NetworkMgr.wifi_was_on = cycle.wifi_was_on
        G_reader_settings:saveSetting("wifi_was_on", cycle.wifi_was_on)
    end

    local s = settings()
    if why == "cancelled" then
        -- A person stopped it: not a failure, and nothing to back off from.
        logger.info("[enhancer] wifisync: cycle", cycle.id, "stopped by the user")
        WifiSync.progress = nil
        WifiSync.reschedule()
        return
    end
    s.bg_sync_last_attempt = os.time()
    s.bg_sync_failures = ok and 0 or (s.bg_sync_failures + 1)
    if ok then s.bg_sync_last_success = os.time() end
    s.bg_sync_last_result = ok and "ok" or (why or "failed")
    save(s)
    WifiSync.progress = nil
    logger.info("[enhancer] wifisync: cycle", cycle.id, ok and "done" or "failed", why or "",
        "failures:", s.bg_sync_failures)
    WifiSync.reschedule()
end

-- The library copy and cover download: after BookOrbit's own sync, while still connected, unless
-- the battery is low. (Covers alone can be switched off; the library copy is what makes browsing
-- and search work offline, so it always runs.)
local function prefetchWanted(bo, _cycle)
    if not bo or not NetworkMgr:isConnected() then return false end
    local cap, charging = battery()
    return Plan.allowPrefetch(cap, charging)
end

local function startPrefetch(cycle, bo)
    cycle.prefetch_at = os.time()
    local s = settings()
    logger.info("[enhancer] wifisync: downloading", cycle.everything and "everything" or "covers")
    local ok, err = pcall(function()
        require("enhancer_prefetch").start(bo, {
            quota = cycle.everything and math.huge or Config.effective(s, "prefetch_per_sync"),
            covers = cycle.everything or Config.get(s, "prefetch_covers"),
            limit = Config.effective(s, "cover_limit"),
            everything = cycle.everything,
            queue_only = cycle.queue_only,
            is_alive = function() return WifiSync.cycle == cycle and not cycle.cancelled end,
            progress = function(p) if WifiSync.cycle == cycle then WifiSync.progress = p end end,
        }, function(result)
            cycle.prefetch_done = true
            local st = settings()
            st.prefetch_last = { at = os.time(), downloaded = result.downloaded or 0, failed = result.failed or 0,
                books = result.catalog and result.catalog.books or nil, skipped = result.skipped,
                error = result.error or (result.catalog and result.catalog.error) or nil,
                everything = cycle.everything or nil }
            G_reader_settings:saveSetting("bookorbit_enhancer", st)
            if cycle.everything and not cycle.cancelled then
                local InfoMessage = require("ui/widget/infomessage")
                local T = require("ffi/util").template
                local _ = require("gettext")
                UIManager:show(InfoMessage:new{
                    text = result.error and T(_("Stopped: %1."), tostring(result.error))
                        or T(_("Done: library copied, %1 covers downloaded."), st.prefetch_last.downloaded),
                    timeout = 8,
                })
            end
        end)
    end)
    if not ok then
        logger.err("[enhancer] wifisync: cover download failed to start:", err)
        cycle.prefetch_done = true
    end
end

-- Waits for BookOrbit's sync queue to drain, then runs the cover step, then finishes.
function WifiSync._pollIdle(cycle)
    if WifiSync.cycle ~= cycle then return end
    -- However it got here, Wi-Fi doesn't stay on past this.
    local prefetch_cap = (cycle.everything or cycle.queue_only) and EVERYTHING_TIMEOUT or PREFETCH_TIMEOUT
    if os.time() - cycle.started > SYNC_TIMEOUT + prefetch_cap then
        return finish(cycle, cycle.sweep_done and cycle.sweep_err == nil, "overall_timeout")
    end
    local bo = bookorbit()
    local busy = false
    if bo and bo.getSyncCoordinatorStatus then
        local ok, st = pcall(bo.getSyncCoordinatorStatus, bo)
        busy = ok and st and (st.current ~= nil or (st.pending_count or 0) > 0)
    end
    -- BookOrbit drops our sweep when a higher-priority one is already queued,
    -- and then on_done never fires: idle for a few seconds counts as done.
    local grace = os.time() - (cycle.sync_started or cycle.started) >= IDLE_GRACE
    if not busy and (cycle.sweep_done or grace) then
        local why = cycle.sweep_err and ("sweep: " .. tostring(cycle.sweep_err)) or nil
        if not cycle.prefetch_at and prefetchWanted(bo, cycle) then startPrefetch(cycle, bo) end
        if cycle.prefetch_at and not cycle.prefetch_done then
            -- A slow or stuck cover download is not a failed sync.
            if os.time() - cycle.prefetch_at > prefetch_cap then
                logger.info("[enhancer] wifisync: cover download took too long, stopping it")
                return finish(cycle, cycle.sweep_err == nil, why)
            end
            UIManager:scheduleIn(IDLE_POLL, WifiSync._pollIdle, cycle)
            return
        end
        return finish(cycle, cycle.sweep_err == nil, why)
    end
    if not cycle.prefetch_at and os.time() - cycle.started > SYNC_TIMEOUT then
        return finish(cycle, false, "sync_timeout")
    end
    UIManager:scheduleIn(IDLE_POLL, WifiSync._pollIdle, cycle)
end

local function runSync(cycle)
    if WifiSync.cycle ~= cycle then return end
    -- Only ever call BookOrbit's jobs while connected: requestSweep prompts otherwise.
    if not NetworkMgr:isConnected() then return finish(cycle, false, "not_connected") end
    local bo = bookorbit()
    if not bo then return finish(cycle, false, "bookorbit_unavailable") end
    logger.info("[enhancer] wifisync: connected, syncing")
    cycle.sync_started = os.time()
    local ok, err = pcall(function()
        bo:requestLifecycleOutboxDrain("enhancer", false)
        if bo.ui and bo.ui.document then
            bo:requestProgressPush(false, false, "enhancer")
        end
        bo:requestSweep(false, "enhancer", {
            quiet = true,
            on_done = function(sweep_err)
                cycle.sweep_done = true
                cycle.sweep_err = sweep_err
            end,
        })
    end)
    if not ok then
        logger.err("[enhancer] wifisync: BookOrbit sync call failed:", err)
        return finish(cycle, false, "sync_error")
    end
    UIManager:scheduleIn(IDLE_POLL, WifiSync._pollIdle, cycle)
end

function WifiSync._connectTimeout(cycle)
    if WifiSync.cycle ~= cycle or cycle.connected then return end
    logger.info("[enhancer] wifisync: no connection after", CONNECT_TIMEOUT, "s")
    NetworkMgr.pending_connection = false
    finish(cycle, false, "no_network")
end

-- Turns Wi-Fi on through our own copy of KOReader's quiet restore script (it waits longer for the
-- access point), then watches for the connection. KOReader's own connectivity check gives up
-- after 45 s and switches Wi-Fi off, which is too short for a slow day.
local function quietConnect(cycle, on_connected)
    local script = "plugins/bookorbit_enhancer.koplugin/enhancer_restore_wifi.sh"
    NetworkMgr.pending_connection = true
    UIManager:broadcastEvent(Event:new("NetworkConnecting"))
    os.execute(string.format("sh '%s' '%s' %d &", script, lfs.currentdir(), CONNECT_SCRIPT_WAIT))
    local started = os.time()
    local tried, next_join = {}, 4     -- seconds after the start of the first, and every later, attempt to join a saved network
    local function poll()
        if WifiSync.cycle ~= cycle or cycle.connected then return end
        NetworkMgr:queryNetworkState()
        -- Nothing connects on its own here (see enhancer_wifi_join.lua), so ask for a saved network.
        if not NetworkMgr.is_connected and os.time() - started >= next_join then
            next_join = os.time() - started + 6
            -- First, add every saved network and let wpa_supplicant pick (no scan to wait for); if that hasn't
            -- connected by the next attempt, scan and add the strongest saved network (enhancer_wifi_join.lua).
            local Join = require("enhancer_wifi_join")
            if not tried.added then
                tried.added = true
                local ok, count = pcall(Join.addSaved)
                logger.info("[enhancer] wifisync: join added", ok and count or "error", ok and "" or count)
            else
                local ok, status, detail = pcall(Join.run, tried)
                logger.info("[enhancer] wifisync: join", ok and status or "error", ok and detail or status)
            end
        end
        if NetworkMgr.is_wifi_on and NetworkMgr.is_connected then
            NetworkMgr.pending_connection = false
            NetworkMgr.wifi_was_on = true
            logger.info("[enhancer] wifisync: connected after", os.time() - started, "s")
            UIManager:broadcastEvent(Event:new("NetworkConnected"))
            return on_connected()
        end
        -- The script switches Wi-Fi off when it gives up (after its first few seconds of start-up).
        if os.time() - started > 8 and not NetworkMgr.is_wifi_on then
            logger.info("[enhancer] wifisync: the connect script gave up")
            NetworkMgr.pending_connection = false
            return finish(cycle, false, "no_network")
        end
        UIManager:scheduleIn(0.5, poll)
    end
    UIManager:scheduleIn(1, poll)
end

local function connect(cycle)
    local radio = quietRadio()
    cycle.we_turned_on = true
    cycle.wifi_was_on = NetworkMgr.wifi_was_on and true or false
    local on_connected = function()
        if WifiSync.cycle ~= cycle then return end
        cycle.connected = true
        UIManager:unschedule(WifiSync._connectTimeout)
        -- Let BookOrbit's own NetworkConnected handlers run first.
        UIManager:scheduleIn(1, runSync, cycle)
    end
    logger.info("[enhancer] wifisync: turning Wi-Fi on quietly via", radio)
    if radio == "restore" then
        quietConnect(cycle, on_connected)
    else
        -- Emulator: turnOnWifi flips a fake flag and broadcasts NetworkConnected.
        NetworkMgr:turnOnWifi(on_connected)
    end
    UIManager:scheduleIn(CONNECT_TIMEOUT, WifiSync._connectTimeout, cycle)
end

local function start(action, everything, queue_only)
    WifiSync.cycle_seq = WifiSync.cycle_seq + 1
    local cycle = { id = WifiSync.cycle_seq, started = os.time(), everything = everything or nil, queue_only = queue_only or nil }
    WifiSync.progress = nil
    WifiSync.cycle = cycle
    logger.info("[enhancer] wifisync: cycle", cycle.id, "start:", action)
    local ok, err = pcall(function()
        if action == "connect_and_sync" then connect(cycle) else runSync(cycle) end
    end)
    if not ok then
        logger.err("[enhancer] wifisync: cycle failed to start:", err)
        finish(cycle, false, "start_error")
    end
end

-- ------------------------------------------------------------- scheduling
function WifiSync.tick(force, everything, queue_only)
    UIManager:unschedule(WifiSync.tick)
    local s = settings()
    local cap, charging = battery()
    local state = {
        now = os.time(),
        enabled = s.bg_sync or force == true,  -- a person asking for a sync doesn't need background sync on
        logged_in = bookorbit() ~= nil,
        connected = NetworkMgr:isConnected(),
        in_flight = WifiSync.cycle ~= nil,
        asleep = WifiSync.asleep,
        battery = cap,
        charging = charging,
        last_attempt = (not force) and s.bg_sync_last_attempt or nil,
        failures = s.bg_sync_failures,
        interval = s.bg_sync_interval,
        quiet_radio = quietRadio() ~= nil,
        saved_networks = (function()
            local ok, n = pcall(function() return require("enhancer_wifi_join").savedCount() end)
            return ok and n or nil
        end)(),
        -- A connection attempt in progress counts as the radio being on.
        radio_on = NetworkMgr:isWifiOn() or NetworkMgr.pending_connection == true
            or NetworkMgr.pending_connectivity_check == true,
        last_network_event = WifiSync.last_network_event,
        manual = force == true,
    }
    local d = Policy.decide(state)
    logger.dbg("[enhancer] wifisync: decide", d.action, d.reason, d.delay)
    if d.action == "wait" then
        if d.delay then UIManager:scheduleIn(d.delay, WifiSync.tick) end
        return d
    end
    start(d.action, everything, queue_only)
    return d
end

--- Anything turned Wi-Fi on or off, or it connected: a person may be using it, so the next
--- background connect waits a few minutes (Policy.QUIET).
function WifiSync.noteNetworkEvent()
    WifiSync.last_network_event = os.time()
end

-- Re-decide after `delay` seconds (default: right away on the next tick).
function WifiSync.reschedule(delay)
    UIManager:unschedule(WifiSync.tick)
    UIManager:scheduleIn(delay or 0.5, WifiSync.tick)
end

--- "Sync now" from a menu: ignores the interval, still quiet. everything = also download all
--- covers and the whole library copy, ignoring the per-sync limits ("Download everything now").
function WifiSync.syncNow(everything, queue_only)
    if WifiSync.cycle then return false end
    UIManager:unschedule(WifiSync.tick)
    return WifiSync.tick(true, everything == true, queue_only == true)
end

--- Stops the sync or download in progress (Wi-Fi goes back off if we turned it on).
function WifiSync.cancel()
    local cycle = WifiSync.cycle
    if not cycle then return false end
    finish(cycle, false, "cancelled")
    return true
end

-- ------------------------------------------------------------- plugin hooks
function WifiSync.attach(ui)
    local first = WifiSync.ui == nil and not WifiSync.started
    WifiSync.ui = ui
    if first then
        WifiSync.started = true
        WifiSync.reschedule(FIRST_CHECK)
    end
end

function WifiSync.detach(ui)
    if WifiSync.ui == ui then WifiSync.ui = nil end
end

function WifiSync.onSuspend()
    WifiSync.asleep = true
    UIManager:unschedule(WifiSync.tick)
    local cycle = WifiSync.cycle
    if cycle then
        -- KOReader kills Wi-Fi on suspend itself; count it as a failed try.
        cycle.skip_disable = true
        finish(cycle, false, "suspended")
        UIManager:unschedule(WifiSync.tick)
    end
end

function WifiSync.onResume()
    WifiSync.asleep = false
    WifiSync.reschedule(FIRST_CHECK)
end

function WifiSync.status()
    local s = settings()
    return {
        enabled = s.bg_sync,
        interval = s.bg_sync_interval,
        last_attempt = s.bg_sync_last_attempt,
        last_success = s.bg_sync_last_success,
        last_result = s.bg_sync_last_result,
        failures = s.bg_sync_failures,
        running = WifiSync.cycle ~= nil,
        everything = WifiSync.cycle ~= nil and WifiSync.cycle.everything == true,
        queue_only = WifiSync.cycle ~= nil and WifiSync.cycle.queue_only == true,
        progress = WifiSync.progress,
        quiet_radio = quietRadio(),
    }
end

return WifiSync
