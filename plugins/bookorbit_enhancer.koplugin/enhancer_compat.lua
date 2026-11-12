--[[--
Which KOReader and BookOrbit plugin versions the Enhancer was built and tested against, and whether this device
runs them. The Enhancer works by wrapping their functions, so on another version some parts may switch
themselves off; this says so plainly instead of leaving it to the log.
Pure: strings in, answers out (unit tested, tests/compat_spec.lua).
--]]
local Compat = {}

Compat.VERSION = "0.1.0"   -- the plugin's own version; a release tag is v<this> (the release workflow checks)

Compat.BUILT_FOR = {
    koreader = "v2026.03",   -- KOReader's git-rev (a release, or "v2026.03-12-gabc..." for a nightly after it)
    bookorbit = "2.1.0",     -- the BookOrbit plugin's PLUGIN_VERSION (ships with BookOrbit v3.6.0)
}

--- Whether KOReader's revision is the release we were built for (a nightly after it is a different build).
function Compat.sameKoreader(rev)
    return type(rev) == "string" and rev == Compat.BUILT_FOR.koreader
end

function Compat.sameBookorbit(version)
    return type(version) == "string" and version == Compat.BUILT_FOR.bookorbit
end

--- The mismatches, as lines to show ({} when both match). A version that can't be read is reported too.
function Compat.check(koreader_rev, bookorbit_version)
    local lines = {}
    if not Compat.sameKoreader(koreader_rev) then
        lines[#lines + 1] = "KOReader is " .. (koreader_rev or "an unknown version") .. "; the Enhancer was built for "
            .. Compat.BUILT_FOR.koreader .. "."
    end
    if not Compat.sameBookorbit(bookorbit_version) then
        lines[#lines + 1] = "The BookOrbit plugin is " .. (bookorbit_version or "an unknown version")
            .. "; the Enhancer was built for " .. Compat.BUILT_FOR.bookorbit .. "."
    end
    return lines
end

--- "Enhancer 0.1.0 · KOReader v2026.03 · BookOrbit plugin 2.1.0": the first line of the parts report.
function Compat.header(koreader_rev, bookorbit_version)
    return "Enhancer " .. Compat.VERSION .. " · KOReader " .. tostring(koreader_rev or "?")
        .. " · BookOrbit plugin " .. tostring(bookorbit_version or "?")
end

--- A key for "already told the user about this pair of versions".
function Compat.key(koreader_rev, bookorbit_version)
    return tostring(koreader_rev) .. "|" .. tostring(bookorbit_version)
end

--- The message shown once per pair of versions, or nil when both match.
function Compat.notice(koreader_rev, bookorbit_version)
    local lines = Compat.check(koreader_rev, bookorbit_version)
    if #lines == 0 then return nil end
    lines[#lines + 1] = "Parts that no longer fit switch themselves off; see Settings > Enhancer > Enhancer parts."
    return table.concat(lines, "\n")
end

return Compat
