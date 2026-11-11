--[[--
The Enhancer's default Home layout for BookOrbit: four pages (Home, Insights, Library, Decor) on the
four-column screen of the Libra Colour, copied from the developer's own board. Applied once on a fresh
install (see enhancer_defaults.lua), and on request from Tools > BookOrbit Enhancer > Reset Home layout.
--]]
return {
    colour = "accents",
    custom = {
        ["4"] = {
            pages = {
                {
                    id = "home",
                    items = {
                        {
                            chrome = "ink",
                            cw = 2,
                            rh = 1,
                            type = "clock",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "toggles",
                        },
                        {
                            chrome = "ink",
                            cw = 2,
                            rh = 1,
                            type = "hero",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            rh = 1,
                            type = "streak",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "also",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            rh = 1,
                            type = "week",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "goalpace",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "library",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "authors",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "series",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "device",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "heatmap",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            props = {
                                source = "up-next-in-series",
                            },
                            rh = 2,
                            type = "shelf",
                        },
                    },
                },
                {
                    id = "insights",
                    items = {
                        {
                            chrome = "line",
                            cw = 4,
                            rh = 2,
                            type = "heatmap",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "forecast",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "hours",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "records",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "yearago",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            props = {
                                source = "finished",
                            },
                            rh = 2,
                            type = "shelf",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "word",
                        },
                    },
                },
                {
                    id = "library",
                    items = {
                        {
                            chrome = "line",
                            cw = 4,
                            props = {
                                source = "pick-back-up",
                            },
                            rh = 2,
                            type = "shelf",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            props = {
                                source = "up-next-in-series",
                            },
                            rh = 2,
                            type = "shelf",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            props = {
                                source = "want-to-read",
                            },
                            rh = 2,
                            type = "shelf",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "collections",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "scopes",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            props = {
                                link = "search",
                            },
                            rh = 1,
                            type = "link",
                        },
                        {
                            chrome = "line",
                            cw = 1,
                            rh = 1,
                            type = "sync",
                        },
                        {
                            chrome = "ink",
                            cw = 2,
                            rh = 1,
                            type = "clock",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "light",
                        },
                    },
                },
                {
                    id = "decor",
                    items = {
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "chapters",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "badge",
                        },
                        {
                            chrome = "ink",
                            cw = 1,
                            rh = 1,
                            type = "analog",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "odometer",
                        },
                        {
                            chrome = "ink",
                            cw = 1,
                            rh = 1,
                            type = "moon",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 2,
                            type = "rings",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "dust",
                        },
                        {
                            chrome = "line",
                            cw = 2,
                            rh = 1,
                            type = "glyph",
                        },
                    },
                },
            },
        },
    },
    preset = "reader",
    started = true,
    tiles = "outline",
    version = 1,
}
