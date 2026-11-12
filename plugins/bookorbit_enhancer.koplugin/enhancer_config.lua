--[[--
Settings for the offline cache: defaults, the choices the menu offers, and
validated get/set. Plain tables in (the plugin's own settings table), so it is
unit tested with busted (tests/config_spec.lua).

The three limits take any whole number in their range, or 0 for "no limit". The menu
shows presets and a custom entry.
--]]
local Config = { KEY = "bookorbit_enhancer", UNLIMITED = 0 }

Config.DEFAULTS = {
    plain_tiles = true,       -- BookOrbit's Home: the clock and Continue reading tiles look like the other tiles
    reader_panel = true,      -- the Kobo-style reading panel instead of KOReader's top and bottom menus
    prefetch_covers = true,   -- download covers during background sync
    prefetch_per_sync = 100,  -- at most this many covers per sync (0 = as many as it can)
    cover_limit = 2000,       -- stop at this many files in the cover cache (0 = no limit)
    -- Features (enhancer_features.lua): each can be switched off in BookOrbit's Settings > Enhancer.
    feat_offline_library = true, -- BookOrbit works offline: the library copy answers lists, no Wi-Fi prompts
    feat_book_pages = true,      -- every book opens offline from stored pages; Queue download; offline status and rating
    feat_light = true,           -- the compact light sheet
    feat_wifi = true,            -- faster Wi-Fi connect (remembered channels, quicker address lookup)
    feat_menubar = true,         -- BookOrbit first in the menu bar
    feat_requests = true,        -- book requests (Settings > Enhancer > Book requests)
    requests_auto_queue = true,  -- a fulfilled book request is queued for download by the next sync
    details_fill = true,         -- store each book's page during sync
    -- Queued downloads (enhancer_queue_run.lua)
    queue_books = 3,             -- books per sync (0 = no limit)
    queue_mb = 150,              -- megabytes per sync (0 = no limit)
    queue_charging_only = false, -- only download queued books while charging
    queue_min_battery = 30,      -- percent, unless charging
}

Config.RANGES = {
    prefetch_per_sync = { min = 10, max = 5000 },
    cover_limit = { min = 100, max = 100000 },
    queue_books = { min = 1, max = 100 },
    queue_mb = { min = 10, max = 10000 },
    queue_min_battery = { min = 5, max = 95 },
}

-- What the menu lists (a custom number is always possible, and "no limit").
Config.PRESETS = {
    prefetch_per_sync = { 50, 100, 250, 500, 1000 },
    cover_limit = { 600, 1000, 2000, 5000, 10000 },
    queue_books = { 1, 3, 5, 10 },
    queue_mb = { 50, 150, 500 },
    queue_min_battery = { 20, 30, 50 },
}

local function allowed(key, value)
    local range = Config.RANGES[key]
    if not range then return type(value) == type(Config.DEFAULTS[key]) end
    if type(value) ~= "number" or value ~= math.floor(value) then return false end
    return value == Config.UNLIMITED or (value >= range.min and value <= range.max)
end

--- The setting's value (0 = no limit), or its default if unset or not valid.
function Config.get(settings, key)
    local value = settings and settings[key]
    if value ~= nil and allowed(key, value) then return value end
    return Config.DEFAULTS[key]
end

--- The value to compare against: math.huge for "no limit".
function Config.effective(settings, key)
    local value = Config.get(settings, key)
    if value == Config.UNLIMITED then return math.huge end
    return value
end

--- Sets a value if it's allowed. Returns true, or false and a reason.
function Config.set(settings, key, value)
    if Config.DEFAULTS[key] == nil then return false, "unknown" end
    if not allowed(key, value) then return false, "invalid" end
    settings[key] = value
    return true
end

--- Whether `value` is one of the presets (so the menu can mark "Custom" otherwise).
function Config.isPreset(key, value)
    for _i, p in ipairs(Config.PRESETS[key] or {}) do
        if p == value then return true end
    end
    return false
end

--- The plugin's settings table inside `reader_settings` (G_reader_settings), created
--- and saved on first use so every caller shares one table.
function Config.store(reader_settings)
    local s = reader_settings:readSetting(Config.KEY)
    if not s then
        s = {}
        reader_settings:saveSetting(Config.KEY, s)
    end
    return s
end

return Config
