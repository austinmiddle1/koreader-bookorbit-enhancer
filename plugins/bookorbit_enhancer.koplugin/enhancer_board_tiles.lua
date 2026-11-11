--[[--
BookOrbit's Home draws the clock and the Continue reading tile with a dark ink fill and white content, and
every other tile as an outline or a pale wash, so those two look inverted next to the rest. This draws them
like the others.

Two parts. BoardWidgets.tile gets a copy of the item with chrome "line" (the default look) in place of "ink",
so the tile itself comes out light. Those two widgets paint their content in INK.white (it was drawn on
black), so while one of them draws, the gray levels trade places with their mirrors (INK and INK_HEX): white text
becomes black, a white button black, light gray notes dark gray, and so on. Photos (the cover) are not touched. The stored board layout is never changed, and
the setting (plain_tiles) switches it off again.
--]]
local logger = require("logger")

local Tiles = { installed = false }

local TYPES = { hero = true, clock = true }

-- Every gray level and its mirror, so text, icons, bars and buttons all come out as the inverse picture.
local PAIRS = { { "black", "white" }, { "g1", "ge" }, { "g2", "gd" }, { "g3", "gc" }, { "g4", "gb" }, { "g5", "ga" }, { "g6", "g9" }, { "g7", "g8" } }

local function mirror(...)
    for _i, tbl in ipairs({ ... }) do
        for _j, pair in ipairs(PAIRS) do
            tbl[pair[1]], tbl[pair[2]] = tbl[pair[2]], tbl[pair[1]]
        end
    end
end

local function enabled()
    local ok, Config = pcall(require, "enhancer_config")
    return not ok or Config.get(Config.store(G_reader_settings), "plain_tiles")
end

-- The table of widget builders BoardWidgets.tile draws from (a local there, found through its upvalues).
local function builders(tile)
    local index = 1
    while true do
        local name, value = debug.getupvalue(tile, index)
        if not name then return nil end
        if name == "W" and type(value) == "table" then return value end
        index = index + 1
    end
end

function Tiles.install()
    if Tiles.installed then return true end
    local ok, Widgets = pcall(require, "bookorbit_board_widgets")
    local ok_metrics, Metrics = pcall(require, "bookorbit_board_metrics")
    if not (ok and ok_metrics) or type(Widgets) ~= "table" or type(Widgets.tile) ~= "function" or type(Metrics.INK) ~= "table" or type(Metrics.INK_HEX) ~= "table" then
        logger.warn("[enhancer] board tiles: BookOrbit's board code not found, tiles stay as they are")
        return false
    end
    local W = builders(Widgets.tile)
    if not W then
        logger.warn("[enhancer] board tiles: BookOrbit's widget table not found, tiles stay as they are")
        return false
    end
    local INK, HEX = Metrics.INK, Metrics.INK_HEX

    for type_name in pairs(TYPES) do
        local orig = W[type_name]
        if type(orig) == "function" then
            W[type_name] = function(...)
                if not enabled() then return orig(...) end
                mirror(INK, HEX)
                local results = { pcall(orig, ...) }
                mirror(INK, HEX)
                if not results[1] then error(results[2], 0) end
                return unpack(results, 2, table.maxn(results))
            end
        end
    end

    local tile = Widgets.tile
    Widgets.tile = function(ctx, item, w, h)
        if type(item) == "table" and item.chrome == "ink" and TYPES[item.type] and enabled() then
            local plain = {}
            for k, v in pairs(item) do plain[k] = v end
            plain.chrome = "line"
            item = plain
        end
        return tile(ctx, item, w, h)
    end
    Tiles.installed = true
    logger.info("[enhancer] board tiles: clock and Continue reading drawn like the other tiles")
    return true
end

return Tiles
