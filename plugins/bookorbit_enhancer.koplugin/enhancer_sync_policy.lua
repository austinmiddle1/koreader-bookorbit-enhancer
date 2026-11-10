--[[--
When to run a background sync. Pure Lua: no KOReader modules, so it is unit
tested with busted (tests/sync_policy_spec.lua). Times are seconds.
--]]
local Policy = {
    DEFAULT_INTERVAL = 30 * 60,
    BACKOFF = { 5 * 60, 10 * 60, 20 * 60 },  -- after 1, 2, 3 failures; then the interval
    LOW_BATTERY = 15,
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
---        Wi-Fi on silently).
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

    if not s.quiet_radio then
        return { action = "wait", delay = interval, reason = "no_quiet_radio" }
    end
    if s.battery and s.battery < Policy.LOW_BATTERY and not s.charging then
        return { action = "wait", delay = interval, reason = "low_battery" }
    end
    return { action = "connect_and_sync", reason = "due" }
end

return Policy
