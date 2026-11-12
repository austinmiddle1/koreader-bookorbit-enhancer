# KOReader BookOrbit Enhancer

One KOReader plugin plus a few userpatches that make a Kobo Libra Colour feel like the
stock Kobo experience, with BookOrbit as the home screen. KOReader and the BookOrbit
plugin stay unforked.

## What is built (spec for each in `docs/spec/`)
- Background Wi-Fi sync, quiet connect with remembered channels (`phase-1-wifi-sync-offline.md`):
  `enhancer_wifisync.lua`, `enhancer_sync_policy.lua`, `enhancer_wifi_join.lua`, `enhancer_restore_wifi.sh`, `enhancer_obtain_ip.sh`.
- BookOrbit works offline with no Wi-Fi prompts (`offline-wifi-prompts.md`): `enhancer_bookorbit_hooks.lua`.
- Local catalog: one SQLite copy of the library answers book lists, Series/Authors, shelves, On device and
  search offline (`local-catalog.md`): `enhancer_catalog*.lua`. Covers: `enhancer_prefetch.lua`, `enhancer_cache_*.lua`.
- Home: modular pages, default layout, plain tiles (`home-pages.md`): `enhancer_board_pages.lua`,
  `enhancer_default_board.lua`, `enhancer_defaults.lua`, `enhancer_board_tiles.lua`.
- Settings: Tools menu (`enhancer_menu.lua`) and an Enhancer group (feature switches, queue limits, library copy,
  covers), Home row and Exit page inside BookOrbit's Settings (`enhancer_bo_settings.lua`, `enhancer_features.lua`,
  `enhancer_queue_page.lua`); menu bar order (`enhancer_menubar.lua`) (`offline-cache-and-settings.md`).
- Reading panel and light sheet (`reader-panel.md`): `enhancer_reader_panel.lua`, `enhancer_reader_hooks.lua`, `enhancer_light.lua`.
- Book requests from the Kobo: sign in to BookOrbit's web API (tokens, no stored password), search, request, my
  requests (`book-requests.md`): `enhancer_requests_plan.lua` (pure), `enhancer_requests_api.lua`,
  `enhancer_requests_page.lua`, `enhancer_requests_widget.lua` (Home widget). Settings > Enhancer > Book requests.
- Emulator dev commands via the devinput file: `catalog sync|syncquick|compare`, `net off|force|on`,
  `cycle` / `cycle all` (background sync / Download everything), `server dead|live`, `book <id>`, `req ...`, `light`,
  `openfile <path>`, `setpos <epub> <percent>`, and `drag x y x2` through scripts/tap.sh (`tap.sh X Y drag X2`).

- Book details for every book, offline book page with "Queue download", download queue run by the sync, offline
  read-status changes (`book-details-and-queue.md`): `enhancer_details*.lua`, `enhancer_book_page.lua`,
  `enhancer_queue*.lua`, `enhancer_status_sync.lua`. Emulator verb `book <id>` opens a book's page.

Out of scope: KOReader core/engine/firmware changes, full retheme, upstreaming.

## Layout
- `plugins/bookorbit_enhancer.koplugin/` — our plugin. `patches/` — userpatches. `tests/` — busted specs.
- `docs/spec/` — one-page spec per phase. Read the relevant one before starting work.
- Plugin modules are named `enhancer_*.lua` (all plugin dirs share `package.path`).
- Reference source, READ-ONLY, never edit:
  - `../koreader/` — KOReader checkout (pinned: v2026.03, matches the Kobo). Key dirs: `frontend/ui/widget/`,
    `frontend/apps/filemanager/`, `frontend/apps/reader/modules/`, `frontend/ui/network/`, `plugins/`.
  - `../bookorbit/koreader-plugin/bookorbit.koplugin/` — the BookOrbit plugin (pinned: v3.6.0, matches the server).

## Hard rules
- Never edit `../koreader` or `../bookorbit`. Change behaviour by wrapping functions from our
  plugin or patches, not by copying files.
- Every wrap checks the target still exists and is wrapped in pcall, so failure logs instead of crashing.
- Prefix every log line with `[enhancer]`.
- Honour the kill switch: `<data dir>/enhancer.disabled` turns everything off. The one exception is `enhancer_devinput.lua` (emulator-only, needs `BOE_DEV_INPUT`),
  which stays on so the emulator can still be driven to test with the Enhancer off.
- Lua is LuaJIT (5.1). Reuse KOReader widgets rather than drawing custom ones.

## Commands
- `scripts/emu.sh` — run the emulator in the foreground (data dir `.emu-home/`, log `logs/emu.log`).
  `-b` skips the rebuild check. Default `EMU_SIZE=3q`: 3/4 of the Libra Colour, 225dpi; Hyprland's
  1.6 scale makes it 947x1259 (1px short). `half` = exact 632x840 @150, `full` = exact 1264x1680 @300. For the Kobo Clara Colour (1072x1448 @300, 6-inch):
  `EMU_SIZE=clara3q` (3/4 scale) or `clara`.
- The emulator is signed in to BookOrbit as a test user; that login lives in `.emu-home/` (git-ignored).
- `scripts/shot.sh [--restart] [--out F]` — save the emulator screen to `shots/latest.png`, then Read it.
  `--restart` stops/relaunches the emulator in the background (needed after any Lua change).
- `scripts/tap.sh x y [tap|hold|double_tap|swipe DIR]` — gesture at screenshot pixel coords.
- `scripts/emu-stop.sh` — stop the emulator.
- `scripts/lint.sh [files]` — luacheck (Lua 5.1 build in ~/.luarocks) with KOReader's config.
- `~/.luarocks/bin/busted tests/` — unit tests (pure-Lua modules only, run from the repo root).
- `scripts/deploy.sh` — lint, test, then copy the plugin (and `patches/*.lua`) to the Kobo over SSH.
  `--usb [DIR]` for a USB-mounted Kobo, `--backup` first saves its settings/history/plugins to `backups/`,
  `--check` tests the connection, `-n` is a dry run. Needs `KOBO_HOST` (env or git-ignored `local.env`);
  see `scripts/lib-kobo.sh`. Restart KOReader on the Kobo afterwards. Don't run it unless asked: it
  changes the user's device.
- `scripts/kobo-progress-to-koreader.py --db <copy of .kobo/KoboReader.sqlite> --root <Kobo mount> [--dry-run]` — carries the
  stock reader's progress (percent, status) into KOReader's per-book files; never overwrites existing ones. KOReader ignores percent-only files:
  a working position needs `last_xpointer` (emulator verb `setpos <epub> <percent>` computes it; see the script's header).
- `scripts/check-wrap-targets.sh <koreader dir> <bookorbit.koplugin dir>` — checks everything in `scripts/wrap_targets.txt` (what we wrap or call) still exists upstream; CI runs it. Add a line there when you wrap something new.
- `scripts/pull-log.sh [-n N | --all]` — copy the Kobo's `crash.log` to `logs/kobo-crash.log` and show our lines.

shot/tap go through `enhancer_devinput.lua` (enabled only by `BOE_DEV_INPUT`, set in emu.sh):
xdotool clicks don't reach XWayland apps on Hyprland, and window grabs come back stale.
Known spots at 3q: top menu = tap 474 30; Tools tab = 297 45. (x2/3 for half, x4/3 for full.)

After any UI change, run `scripts/shot.sh` and look at the screenshot before saying it's done.
