# Offline cache and a settings menu

> **Superseded in part:** the per-list saved pages described below (Series/Authors/entry lists, the
> "Saved lists to keep" limit, "Clear saved lists") were replaced by the local catalog; see
> `local-catalog.md`. Covers, the settings menu, limits, "Download everything" and Stop still work as
> written here.

**Problem (measured in the emulator, 531-book library):** offline, Library shows only pages you
visited (BookOrbit keeps 24 saved list pages in total), Series, Authors, Collections and
SmartScopes never work (BookOrbit saves book lists only), and only the 141 covers you happened to
see are on disk (covers download when a book is shown, and a page ahead). Everything the plugin
keeps is about 10 MB, so size isn't the issue; coverage is.

**Out of scope (later): whole-library sync**, which would build Library, Series, Authors and On
device lists from a full local copy of the library's book data.

## What changes

### 1. Save Series, Authors, Collections, SmartScopes, Shelves
Wraps `loadSection` / `loadShelves` / `fetch` on BookOrbit's catalog (same hooks module). Online, the
answer for each is saved in BookOrbit's own saved-list store (`cache/bookorbit/lists/`, keyed by
account + section + query like book pages). Offline, `fetch` returns the saved answer, so the page
draws with no further changes. `fetch` only gets a label and a closure, so `loadSection` /
`loadShelves` leave a note on the catalog and `fetch` matches it by its exact label and builds the key
when the request arrives (the page size only exists by then); the Shelves page makes three fetches
with one label, so they're counted.
Series and Authors are paged by `offset` on servers with list support (`page` on older ones), and the
A-Z rail jumps to a letter's exact start offset. The background sync (3) therefore fetches, for Series and
Authors: every page, plus the page at each letter's start offset (`buckets[].index` in page 1's answer),
under the same keys. The request parameters come from BookOrbit's own `listSectionParams`, run on a
stand-in for its catalog widget: they depend only on the screen size, the saved list/grid choice and
the server's capabilities, so nothing has to have been opened first, and a rotated screen or a changed
view gets its own pages on the next sync. (The capabilities come from BookOrbit's memory, our saved
copy, or one request.) The page size recorded when a list is opened online is only a fallback. Pages
younger than a day aren't fetched again, at most
40 fetches a run, so a big library fills in over a few syncs. Shelves lists are fetched every day.

**The books of each series and author.** Opening one asks for its books under a request that depends on
the entry: a series by its id (or name), an author by id sorted by series, each with a page size of 100
(so the whole list is one page; a longer one is followed up to 5 pages). The sync builds those requests with
BookOrbit's own `paramsForEntry`, `effectiveOrder`, `listBookPageSize` and `listDecorateBookQuery` on the same
stand-in, for every entry on the Series and Authors lists it has saved, 100 a sync (in batches of 10 per
subprocess), and refreshes them after a week. About 480 lists for 83 series and 396 authors.
Limits that remain: search, non-default sorts and filters are not saved, and the lists are only as fresh as the
last sync (a week for a series' or author's books).

### 2. Keep more saved pages
BookOrbit prunes saved lists at `ListCache.MAX` (24, read at prune time). We set it from a setting
(default 800; a list is 5 to 14 KB, so 800 is about 5 MB; the whole test library needs about 600). BookOrbit's
`put` scans the whole folder to prune on every save, which is slow with hundreds of files, so ours writes the
same file format directly (`Tools.writeList`) and prunes in one pass every 20 saves and at the end of a sync. KOReader also leaves a `.lua.old`
backup beside each page it saves over, which BookOrbit's pruning never removes (so they pile up as
orphans); we delete each page's backup right after saving it, and Clear removes any left.

### 3. Download covers during background sync
After a sync cycle's BookOrbit work is idle (and while still connected), a bounded step:
- Ask the server for candidate books, in priority order, each in one subprocess: books on this
  device (`ids=` query, as On device does), then Reading (`readStatus=reading`, most recently read),
  then recently added, page by page (100 per page, at most 8 pages a run).
- Skip covers already on disk. BookOrbit names them `<book id>_<digits of updatedAt>.jpg` in
  `cache/bookorbit/`; we use the same key, so BookOrbit finds them.
- Download up to **covers per sync** (default 40) with BookOrbit's own call
  (`client:downloadCatalogThumbnail`), 10 per subprocess so a suspend can interrupt.
- Only fill free room under the **cover limit** (a count of files in the cover folder, default 2,000;
  author portraits count too). We never evict to make room: that would download and delete the same
  covers every run once the library outgrows the limit. If the limit is lowered, the oldest covers are
  removed down to it. BookOrbit itself trims the folder to the newest 600 files (900 as a hard cap) whenever
  its catalog has written covers; those two numbers are constants inside its code, so we set them from our
  limit (plus 100, for author portraits) by writing the upvalues `THUMBNAIL_CACHE_MAX_FILES` and
  `THUMBNAIL_CACHE_HARD_FILES` of its prune functions with `debug.setupvalue`, when the plugin loads and
  when the limit changes (checked to exist; a warning is logged and its 600 stays if it doesn't),
  and the menu shows an "about N MB" estimate (63 KB a cover, measured).
- Don't rescan the library every run: stop as soon as the quota is filled; after a full scan finds
  nothing missing, check only the first page until a day has passed.
- After a batch, tell BookOrbit's open catalog to forget which covers it thought were missing.
- Skipped when the client can't fork a subprocess (it would run on the UI thread).
- A cover that fails to download is not retried for a day, and only counts as failed if the sync was
  still going and connected afterwards (a suspend, the time cap or a dropped Wi-Fi are not the cover's
  fault).
- Time: the step has its own 4-minute cap, and a cycle as a whole (sync plus covers) ends, Wi-Fi off,
  after 9 minutes whatever it's doing.
- List pages respect "Saved lists to keep": the step fetches only while at least 10 slots are free,
  because BookOrbit would otherwise prune the oldest page on every save and the next sync would fetch
  it again.
- Also records the books it saw in our book store, which improves the offline On device list.
- Skipped with a low battery (under 30%, not charging), or if turned off.
- A library scan walks up to 500 pages of 100 books (it stops once the quota is filled), so large
  libraries are covered, not just the first 800 books.

### 4. Settings menu (Tools > BookOrbit Enhancer)
```
Background sync                [x]
Sync interval: 30 min          >   15 / 30 / 60 / 120
Sync now
Last sync: ...
Offline cache                  >
    Download covers during sync [x]
    Download everything now... (asks first; ignores the per-sync limits; refetches every list)
    Stop downloading           (only while something is running)
    Covers per sync: 100       >   50 / 100 / 250 / 500 / 1,000 / As many as possible / Custom...
    Cover cache limit: 2,000   >   600 / 1,000 / 2,000 / 5,000 / 10,000 / No limit / Custom...  (about-MB hints)
    Saved lists to keep: 5,000 >   1,000 / 2,500 / 5,000 / 10,000 / No limit / Custom...
    Now: 141 covers (8.9 MB), 13 saved lists
    Covers 2026-11-10 18:30: 40 new, 25 list pages
    Clear covers...            (asks first)
    Clear saved lists...       (asks first)
Apply recommended settings
```
Settings live in the plugin's own settings table (`bookorbit_enhancer`). The three limits take any whole
number in their range (per sync 10 to 5,000; covers and lists 100 to 100,000) or 0 for no limit, so the
presets are only shortcuts; a stored value outside the range is ignored. Custom... is a number stepper.

**Download everything now** runs a sync cycle in "everything" mode: it works whether or not background sync
is on (a manual sync doesn't need it), connects Wi-Fi quietly if needed, skips the per-sync batch sizes,
refetches every saved list instead of trusting the day/week freshness, and downloads every missing cover
(up to the cover limit). It has its own 2-hour cap, reports progress in the menu's status line ("Downloading
everything... N lists, covers X of Y"), shows "Done: N lists and M covers downloaded." at the end, and Stop
ends it, with Wi-Fi going back off and the sync not counted as a failure. "Clear covers" removes only cover files, never icons or other caches.

## Modules
- `enhancer_config.lua` pure: defaults, allowed choices, get/set with validation (busted).
- `enhancer_cache_plan.lua` pure: cover key (same as BookOrbit's), pick missing covers within a
  quota and a byte budget, pick files to remove when over budget (busted).
- `enhancer_prefetch.lua` the background step (network, subprocesses, files).
- `enhancer_cache_tools.lua` disk usage and clearing for the menu.
- `enhancer_menu.lua` the whole Tools menu entry (moved out of `main.lua`).
- Hooks gain the section save/serve, the saved-list limit and the `.old` cleanup;
  `enhancer_wifisync.lua` runs the prefetch after the sync, with its own 4-minute cap, stopping between
  batches if the cycle ends (suspend, timeout) and not counting a slow prefetch as a failed sync.

## Test plan
busted for the pure modules. Emulator: open Series, Authors, Collections online, go offline, open
them (and a never-opened one); run Sync now with covers missing and watch the count rise, the
settings menu read it, a lowered limit prune, Clear covers and Clear saved lists; confirm Wi-Fi
goes off after the cycle and a low battery skips the step.

## Emulator results (2026-11-10, 531-book test library)
- Menu: Tools > BookOrbit Enhancer > Offline cache shows the toggles, choices (radio, with MB hints),
  live status, and the last run; Clear covers / Clear saved lists ask first, remove only what they say
  (icons untouched), and the status line updates afterwards.
- Sync now with Wi-Fi off: the cycle turned Wi-Fi on, finished BookOrbit's sync, downloaded 40 covers
  (141 to 181) and the list pages (about 25 s), and turned Wi-Fi off. A second run with the limit set
  to 150 trimmed 181 to 150, downloaded nothing and reported "cache is full".
- Offline after syncing: Series opens, turns pages (2 of 9) and jumps by letter (H - J, 4 of 9); Authors
  jumps to L (22 of 41); the three Shelves lists open; covers added by the sync show without a restart.
- A section page that wasn't saved still says "Not saved on this device. Tap to connect."
- Four syncs in a row from a fresh start: 40 + 40 + 8 list pages, then 0 (everything fresh, 103 saved
  lists); covers rose 40 a run. Tapping a series that was never opened, offline: the "Not saved" message,
  no crash. Switching Series to grid view online changed the recorded page size (10 to 12, written to
  disk) and the next sync fetched the 25 pages for the new size.
- First load: from a state where Series and Authors had never been opened (13 saved Library pages, no
  recorded sizes), the first Sync now saved 40 list pages; offline, Series then showed page 2 and a jump
  to H with no misses.
- Books of each series and author: from a fresh state, four syncs saved 582 lists (40 + 150 per sync at that
  time, then 0 once everything was fresh); offline, opening a series ("A Song of Ice and Fire") and an author
  ("A.J. Finn") from their lists showed the books with the "Offline, saved list from N min ago" band. A first
  sync took about 90 s with the fill running, then about 25 s; 585 lists use 3.5 MB.
- Things to know: saved Series/Authors pages show no "Offline, saved ..." band, unlike Library; a changed page size leaves the old pages to be pruned
  later; every page is fetched again after a day.
- Not tested here: the low-battery skip (the emulator is at 99%; unit-tested only), the no-fork skip,
  suspend in the middle of a download, a real Kobo's Wi-Fi and timing, a library over 600 books.

- Limits and Download everything (emulator, 531 books): the new defaults show (100 per sync, 2,000 covers,
  5,000 lists), the presets read with MB hints, "No limit" and "Custom..." (a stepper, default shown). The
  log confirms BookOrbit's cover cap was set to 2100 from the 2,000 limit. From a fresh state, Download
  everything took about 5.5 minutes and saved 582 lists (every list refetched) and 529 covers (34 MB); Stop
  ended another run after about 30 s, Wi-Fi went back off and the failure count stayed 0.
- Not tested here: "No limit" on a library over 600 books (the cap override is only read in the log),
  the end-of-run "Done" message on a real Kobo, a suspend during a long run (the Kobo sleeping ends the
  cycle), and anything on the Kobo.

## Health: which parts are active

Every hook the Enhancer installs can switch itself off if a KOReader or BookOrbit update moves what it
looks for, and the only trace was a log line. `enhancer_health.lua` records the result of nine installs
(faster DHCP, menu bar order, wifi join, light sheet, reader panel, offline hooks, plugin hooks, board
tiles, settings page group); an install that returns false or throws counts as off. The result shows as
"Enhancer parts: N of M parts active" in BookOrbit's Settings > Offline & library (Health) and in
Tools > BookOrbit Enhancer; tapping lists the parts that are off.
