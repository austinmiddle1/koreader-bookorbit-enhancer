--[[--
When to run a background sync. Pure Lua: no KOReader modules, so it is unit
tested with busted (tests/sync_policy_spec.lua). Times are seconds.
--]]
local Policy = {
    DEFAULT_INTERVAL = 30 * 60,
    BACKOFF = { 5 * 60, 10 * 60, 20 * 60 },  -- after 1, 2, 3 failures; then the interval
    LOW_BATTERY = 15,
    QUIET = 3 * 60,  -- leave Wi-Fi alone this long after anyone else used it
}

-- Seconds to wait after the last attempt.
function Policy.delayAfter(failures, interval)
    interval = interval or Policy.DEFAULT_INTERVAL
    if not failures or failures <= 0 then return interval end
    local step = Policy.BACKOFF[failures]
    if not step then return interval end
    return math.min(step, interval)
end

--- state: now, enabled, logged_in, connected, in_flight, asleep, battery (0-100 or nil),
---        charging, last_attempt (nil = never), failures, interval, quiet_radio (can turn
---        Wi-Fi on silently), radio_on (Wi-Fi is on or being turned on), last_network_event
---        (when anything last turned Wi-Fi on or off, or it connected), manual (a person
---        asked for this sync), saved_networks (how many Wi-Fi networks KOReader has saved; nil = unknown).
--- Returns { action = "wait" | "sync" | "connect_and_sync", delay = seconds until worth
--- asking again (nil = only on a state change), reason = string }.
function Policy.decide(s)
    local interval = s.interval or Policy.DEFAULT_INTERVAL
    if not s.enabled then return { action = "wait", reason = "disabled" } end
    if not s.logged_in then return { action = "wait", reason = "logged_out" } end
    if s.asleep then return { action = "wait", reason = "asleep" } end
    if s.in_flight then return { action = "wait", reason = "in_flight" } end

    if s.last_attempt then
        local due = s.last_attempt + Policy.delayAfter(s.failures, interval)
        if s.now < due then
            return { action = "wait", delay = due - s.now, reason = "not_due" }
        end
    end

    if s.connected then return { action = "sync", reason = "due" } end

    -- Wi-Fi is on but not connected: somebody is connecting by hand. Our quiet restore script
    -- tears Wi-Fi down when it fails, which would kill their attempt, so keep out of the way.
    if s.radio_on then return { action = "wait", delay = 60, reason = "wifi_busy" } end
    if not s.manual and s.last_network_event and s.now - s.last_network_event < Policy.QUIET then
        return { action = "wait", delay = Policy.QUIET - (s.now - s.last_network_event) + 1, reason = "recent_wifi_activity" }
    end

    -- A Kobo that has never been given a Wi-Fi network (a new one): there is nothing to connect to until a person
    -- picks one (KOReader's Network menu), so don't try, and don't turn the radio on for nothing.
    if s.saved_networks == 0 then
        return { action = "wait", delay = interval, reason = "no_saved_network" }
    end
    if not s.quiet_radio then
        return { action = "wait", delay = interval, reason = "no_quiet_radio" }
    end
    if s.battery and s.battery < Policy.LOW_BATTERY and not s.charging then
        return { action = "wait", delay = interval, reason = "low_battery" }
    end
    return { action = "connect_and_sync", reason = "due" }
end

return Policy
