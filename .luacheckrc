-- Lint settings for CI and for anyone without a KOReader checkout (scripts/lint.sh uses KOReader's own file when it has one;
-- this is the same rules, trimmed to what this repo needs).
unused_args = false
std = "luajit"
self = false

globals = {
    "G_reader_settings",
    "G_defaults",
    "table.pack",
    "table.unpack",
}

read_globals = {
    "_ENV",
}

-- busted's globals in the specs
files["tests/*"].std = "+busted"
files["tests/*"].globals = { "package" }

-- 211/__*: unused locals named __*; 631: line too long
ignore = {
    "211/__*",
    "231/__",
    "631",
    "dummy",
}
