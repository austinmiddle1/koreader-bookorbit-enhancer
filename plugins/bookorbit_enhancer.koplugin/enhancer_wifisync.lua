--[[--
Background Wi-Fi sync: every so often, quietly bring Wi-Fi up, let BookOrbit
sync, and take Wi-Fi down again. Never shows anything. Spec:
docs/spec/phase-1-wifi-sync-offline.md.

State lives in this module, not in the plugin instance: KOReader rebuilds the
plugin on every file manager <-> reader switch, but a cycle may span one.
--]]
local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local Policy = require("enhancer_sync_policy")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local SETTINGS_KEY = "bookorbit_enhancer"
local CONNECT_TIMEOUT = 60
local SYNC_TIMEOUT = 5 * 60
local IDLE_POLL = 2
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
    s.bg_sync_last_attempt = os.time()
    s.bg_sync_failures = ok and 0 or (s.bg_sync_failures + 1)
    if ok then s.bg_sync_last_success = os.time() end
    s.bg_sync_last_result = ok and "ok" or (why or "failed")
    save(s)
    logger.info("[enhancer] wifisync: cycle", cycle.id, ok and "done" or "failed", why or "",
        "failures:", s.bg_sync_failures)
    WifiSync.reschedule()
end

-- Waits for BookOrbit's sync queue to drain, then finishes.
function WifiSync._pollIdle(cycle)
    if WifiSync.cycle ~= cycle then return end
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
        return finish(cycle, cycle.sweep_err == nil, cycle.sweep_err and ("sweep: " .. tostring(cycle.sweep_err)))
    end
    if os.time() - cycle.started > SYNC_TIMEOUT then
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
    pcall(function() NetworkMgr:unscheduleConnectivityCheck() end)
    NetworkMgr.pending_connection = false
    finish(cycle, false, "no_network")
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
        NetworkMgr:restoreWifiAsync()
        NetworkMgr:scheduleConnectivityCheck(on_connected)
    else
        -- Emulator: turnOnWifi flips a fake flag and broadcasts NetworkConnected.
        NetworkMgr:turnOnWifi(on_connected)
    end
    UIManager:scheduleIn(CONNECT_TIMEOUT, WifiSync._connectTimeout, cycle)
end

local function start(action)
    WifiSync.cycle_seq = WifiSync.cycle_seq + 1
    local cycle = { id = WifiSync.cycle_seq, started = os.time() }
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
function WifiSync.tick(force)
    UIManager:unschedule(WifiSync.tick)
    local s = settings()
    local cap, charging = battery()
    local state = {
        now = os.time(),
        enabled = s.bg_sync,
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
    }
    local d = Policy.decide(state)
    logger.dbg("[enhancer] wifisync: decide", d.action, d.reason, d.delay)
    if d.action == "wait" then
        if d.delay then UIManager:scheduleIn(d.delay, WifiSync.tick) end
        return d
    end
    start(d.action)
    return d
end

-- Re-decide after `delay` seconds (default: right away on the next tick).
function WifiSync.reschedule(delay)
    UIManager:unschedule(WifiSync.tick)
    UIManager:scheduleIn(delay or 0.5, WifiSync.tick)
end

--- "Sync now" from a menu: ignores the interval, still quiet.
function WifiSync.syncNow()
    if WifiSync.cycle then return false end
    UIManager:unschedule(WifiSync.tick)
    return WifiSync.tick(true)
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
        quiet_radio = quietRadio(),
    }
end

return WifiSync
