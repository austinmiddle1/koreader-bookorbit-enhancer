--[[--
The settings the Enhancer needs (spec: docs/spec/phase-1-wifi-sync-offline.md),
applied once so anything you change afterwards is kept. Each default carries
the version it arrived in, so a new one is applied without resetting ones you
have since changed. Bump VERSION when adding one. Plain tables in, so it is
unit tested with busted (tests/defaults_spec.lua).
--]]
local Defaults = { VERSION = 2, KEY = "bookorbit_enhancer" }

--- reader_settings: G_reader_settings (readSetting/saveSetting/flush).
--- bo_settings: BookOrbit's settings table (nil if the plugin isn't there).
--- force: apply even if already applied (menu: "Apply recommended settings").
--- Returns the list of changes made, or nil if nothing was applied.
function Defaults.apply(reader_settings, bo_settings, force)
    if type(bo_settings) ~= "table" then return nil end
    local state = reader_settings:readSetting(Defaults.KEY) or {}
    local applied = state.defaults_version or 0
    if not force and applied >= Defaults.VERSION then return nil end

    local changes = {}
    local function set(since, label, current, wanted, write)
        if (force or since > applied) and current ~= wanted then
            write()
            table.insert(changes, label)
        end
    end
    -- BookOrbit refuses Auto sync on Kobo unless Wi-Fi turns on by itself.
    set(1, "wifi_enable_action", reader_settings:readSetting("wifi_enable_action"), "turn_on", function()
        reader_settings:saveSetting("wifi_enable_action", "turn_on")
    end)
    set(1, "auto_sync", bo_settings.auto_sync, true, function() bo_settings.auto_sync = true end)
    set(1, "skip_sync_when_offline", bo_settings.skip_sync_when_offline, true, function()
        bo_settings.skip_sync_when_offline = true
    end)

    -- "Make BookOrbit home": open at startup and after closing a book.
    set(2, "catalog_auto_open", bo_settings.catalog_auto_open, "home", function()
        bo_settings.catalog_auto_open = "home"
    end)

    state.defaults_version = Defaults.VERSION
    reader_settings:saveSetting(Defaults.KEY, state)
    reader_settings:flush()
    return changes
end

return Defaults
