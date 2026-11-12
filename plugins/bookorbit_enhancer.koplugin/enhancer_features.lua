--[[--
The Enhancer's features, as BookOrbit's Settings > Enhancer lists them. Pure: settings tables in, answers out
(unit tested, tests/features_spec.lua).

Each feature has a settings key (enhancer_config.lua). `restart` features are wrapped once at startup, so a
change applies after KOReader restarts; the others check the setting each time they run. A feature can need
another (book pages need the offline library, whose wraps open them).
--]]
local Config = require("enhancer_config")

local Features = {}

--- { key =, icon =, label =, sub =, restart = true|nil, needs = key|nil }, in the order the page lists them.
Features.LIST = {
    { key = "feat_offline_library", icon = "cloud-off", label = "Offline library", restart = true,
      sub = "Lists, Series, Authors and search work with no connection, and nothing asks for Wi-Fi" },
    { key = "feat_book_pages", icon = "book-open-text", label = "Offline book pages and queue", needs = "feat_offline_library",
      sub = "Every book opens offline; Queue download, status and ratings are sent on the next sync" },
    { key = "reader_panel", icon = "sliders-horizontal", label = "Reading panel",
      sub = "One Kobo-style panel instead of KOReader's two menus" },
    { key = "feat_light", icon = "sun", label = "Light sheet",
      sub = "Compact brightness and warmth sheet" },
    { key = "plain_tiles", icon = "layout-grid", label = "Plain Home tiles",
      sub = "Clock and Continue reading drawn like the other tiles" },
    { key = "feat_requests", icon = "book-heart", label = "Book requests",
      sub = "Ask BookOrbit for books that aren't in the library, and follow them" },
    { key = "feat_wifi", icon = "wifi", label = "Faster Wi-Fi connect", restart = true,
      sub = "Remembered channels and a quicker address lookup" },
    { key = "feat_menubar", icon = "menu", label = "BookOrbit first in the menu bar", restart = true,
      sub = "BookOrbit's button leads the top bar" },
}

--- Whether the feature is on in `settings` (a feature whose dependency is off counts as off).
function Features.enabled(settings, key)
    if not Config.get(settings, key) then return false end
    for _i, feature in ipairs(Features.LIST) do
        if feature.key == key and feature.needs then return Features.enabled(settings, feature.needs) end
    end
    return true
end

--- The setting's own value, ignoring dependencies (what the toggle shows).
function Features.switch(settings, key) return Config.get(settings, key) == true end

--- How many features are on.
function Features.count(settings)
    local on = 0
    for _i, feature in ipairs(Features.LIST) do
        if Features.enabled(settings, feature.key) then on = on + 1 end
    end
    return on, #Features.LIST
end

--- The saved settings of this device, for callers that don't have them at hand.
function Features.on(key)
    local ok, result = pcall(function() return Features.enabled(Config.store(G_reader_settings), key) end)
    return not ok or result  -- if the settings can't be read, behave as on
end

return Features
