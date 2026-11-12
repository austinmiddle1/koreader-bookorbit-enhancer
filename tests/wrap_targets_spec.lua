-- scripts/wrap_targets.txt lists what the plugin wraps or calls in KOReader and BookOrbit; the CI job checks those
-- against upstream checkouts. This checks the list is still true to the plugin: every name is used by its code.
local function read(path)
    local f = assert(io.open(path, "r"))
    local text = f:read("*a")
    f:close()
    return text
end

describe("wrap targets", function()
    it("lists only names the plugin still uses", function()
        local code = {}
        local ls = assert(io.popen("ls plugins/bookorbit_enhancer.koplugin/*.lua"))
        for path in ls:lines() do code[#code + 1] = read(path) end
        ls:close()
        local all = table.concat(code, "\n")
        local unused, count = {}, 0
        for line in read("scripts/wrap_targets.txt"):gmatch("[^\n]+") do
            local where, name = line:match("^(%a+)%s+(%S+)")
            if where and not line:match("^#") then
                count = count + 1
                if not all:find(name, 1, true) then unused[#unused + 1] = name end
            end
        end
        assert.is_true(count > 50)
        assert.are.same({}, unused)
    end)
end)
