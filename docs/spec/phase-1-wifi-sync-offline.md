# Phase 1: background Wi-Fi sync + offline home page

**Gate (on the Kobo):** a day offline with no Wi-Fi prompts; syncs on its own once home.
Background on the offline part: `offline-wifi-prompts.md`.

## What you see
- Nothing, most of the time. Every 30 min (while awake) the Kobo quietly turns Wi-Fi on, runs a
  BookOrbit sync, and turns Wi-Fi off again. No "Connecting…", no "Scanning…", no prompts.
- If home Wi-Fi isn't there, it gives up after 60 s and retries later (5, 10, 20 min, then every
  30 min). Nothing is shown.
- If Wi-Fi is already on (you turned it on), it just syncs and leaves Wi-Fi alone.
- BookOrbit home page with Wi-Fi off: lists you've opened before open from the device (with
  BookOrbit's own "offline" band). "On device" always opens. A list never seen before shows
  "Not saved on this device. Tap to connect." and tapping that connects as usual.
- Plugin menu (Tools > BookOrbit Enhancer): Background sync on/off, interval, Sync now, last
  result.

## How (all in our plugin, BookOrbit and KOReader unmodified)

### `enhancer_sync_policy.lua` (pure Lua, busted tests)
`decide(state)` → `{ action = "wait" | "sync" | "connect_and_sync", delay, reason }`.
Inputs: now, enabled, logged in, connected, in flight, asleep, battery %, charging,
last attempt, last success, consecutive failures, interval. Rules:
- Off, logged out, asleep or already in flight → wait.
- Battery below 15 % and not charging → wait (don't drain).
- Not due yet (last attempt + delay > now) → wait for the rest.
- Due: connected → `sync`; otherwise → `connect_and_sync`.
- Delay after a failure: 5, 10, 20 min, then the interval. After a success: the interval.

### `enhancer_wifisync.lua` (glue)
- **Quiet radio:** on Kobo (`Device:hasWifiRestore()`) use the path KOReader uses on resume:
  `NetworkMgr:restoreWifiAsync()` + `scheduleConnectivityCheck(cb)`. It shows nothing and
  broadcasts `NetworkConnected`. `turnOnWifi` is *not* used: on Kobo it goes through
  `reconnectOrShowNetworkMenu`, which always shows "Scanning…" / "Connected to …".
  That path sets `wifi_was_on`; we save and restore it.
  Emulator: flips the fake Wi-Fi flag with `turnOnWifi`. Other devices: background sync is
  unavailable (no quiet path).
- **Own timeout** of 60 s: the connectivity check never calls back on failure.
- **Sync:** once connected, call BookOrbit's own jobs:
  `requestLifecycleOutboxDrain("enhancer", false)`, `requestSweep(false, "enhancer", { quiet = true, on_done })`,
  and a progress push if a book is open. These are non-interactive; `requestSweep` is only
  called while connected because it prompts otherwise.
- **Finish:** wait until BookOrbit's sync coordinator is idle (cap 5 min), then
  `NetworkMgr:disableWifi()` only if we turned Wi-Fi on, and put `wifi_was_on` back. Idle for
  4 s counts as done even without our sweep's `on_done`: BookOrbit drops our sweep when a
  higher-priority one is already queued. Known limit: if you start using Wi-Fi yourself during a
  cycle (under a minute), it goes off with it.
- **Timers** live at module level (the plugin instance is rebuilt on every file manager ↔
  reader switch). Cancelled on suspend; on resume we re-decide from wall-clock time.

### `enhancer_bookorbit_hooks.lua` + `enhancer_bookstore.lua` (offline home page)
Installed once per process on `BookOrbitCatalog` (mixins are copied onto that class, so one wrap
covers every caller). Each wrap checks its target exists and runs under pcall.
- **`fetch`**: offline (`not NetworkMgr:isConnected()`) returns `nil, "offline"` without
  touching the network. `listSavedPage` accepts that, so the saved page shows. (Also makes
  the emulator's fake Wi-Fi-off behave like real offline.)
- **`runConnected`**: offline *and* inside a read path (`loadBooks`, `loadSection`,
  `loadShelves`, `loadDashboardRoot`, `refreshCurrent`, `loadAdjacentPageBook`) → run the job
  directly instead of prompting. Downloads, bulk download, search, read status and rating keep
  the prompt: those need the server.
- **`showRetry`/`errorText`**: an `"offline"` error reads "Not saved on this device. Tap to
  connect."; its retry connects for real (one-shot flag that skips the bypass).
- **`fetchBookPage`** for the On device list (`on_device_filter`), offline: answers locally,
  one page at a time at the list's own page size (`enhancer_paging.lua`). Ids from BookOrbit's
  on-device map, book data from our own store (`<data>/cache/enhancer/books.lua`, filled from
  list pages, the dashboard and book details as BookOrbit saves them; written at most every
  30 s and on sleep), else title from the file's KOReader metadata or name, cover from
  BookOrbit's cover cache. Online it's unchanged.
- **`listEnsureCapabilities`** + **`Capabilities.remember`**: BookOrbit learns the server's
  capabilities once per session, in memory, and they change the list request. After a restart
  offline every saved page missed. We save the last answer and reuse it offline.
- **`loadBookDetail`** / **`showBookActionSheetForEntry`**: offline with no saved details, a
  book on the device opens directly; any other shows "Tap to connect" instead of a prompt.
- **`requestAnnotationExchange`** (BookOrbit plugin class): skipped offline unless it's the
  manual diagnostics retry. See the audit.

## Required settings (check on the Kobo)
| Setting | Value | Why |
| --- | --- | --- |
| BookOrbit › Auto sync | on | Captures progress when a book closes or the Kobo sleeps |
| BookOrbit › Skip sync when offline | on | Its automatic pulls/matches otherwise prompt for Wi-Fi |
| KOReader › Network › Action when Wi-Fi is off | Turn on | BookOrbit turns Auto sync off on Kobo without it |
| BookOrbit › Settings › Opening BookOrbit | Make BookOrbit Home | Opens BookOrbit at startup and again after closing a book |

The last one means a tap that truly needs the server connects without asking (stock-Kobo
behaviour) instead of a yes/no prompt.

**Set automatically** (`enhancer_defaults.lua`): on the first start with BookOrbit loaded, the
plugin sets all four, saves them, and records `defaults_version` in its own settings. It never
sets them again, so turning one off later sticks. Each default records the version it arrived
in, so adding one later doesn't reset the others. On that very first start the startup open
doesn't happen yet (BookOrbit has already read the setting); it takes effect from the next
start, and after closing a book straight away. Tools › BookOrbit Enhancer › *Apply
recommended settings* sets them again on request. To roll out a changed default, bump
`Defaults.VERSION`. This overrides an existing "Action when Wi-Fi is off" choice once.

## Audit: BookOrbit paths that can prompt without a tap (v3.6.0)
- `onReaderReady` → open-book match / annotation sync: guarded by `shouldSkipAutoSyncOffline`.
- `_onResume` → progress pull with `ensure_networking`: guarded.
- `requestAnnotationExchange` (`main.lua:756`) calls `willRerunWhenConnected` unguarded. Its
  caller, the open-book annotation scheduler, fires after a delay, by which time Wi-Fi may be
  off (our cycle turns it off). With "Turn on" that shows "Connecting to Wi-Fi…". We wrap it.
- Annotation retry: guarded. Periodic push and outbox drains: never prompt (`ensure_networking=false` / non-interactive).
- `requestSweep`: always `willRerunWhenConnected`; only safe to call when connected (we do).
- `requestProgressPull(true, …)` after a successful open-book match: only runs after a match,
  which needed a connection.
So with "Skip sync when offline" on, plus our wrap, nothing automatic prompts.

## Can only be checked on the Kobo
- `restoreWifiAsync` really is silent, and how long it takes to connect.
- Wi-Fi is really off after each cycle; battery drain over a day.
- Sleep/wake mid-cycle leaves nothing half-done.

Module files are prefixed `enhancer_`: every plugin folder is on `package.path`, so a bare
name like `wifisync` could load another plugin's file.

## Emulator results (2026-11-10)
- Defaults: from a clean settings file the plugin set the settings on first start; a setting turned off by hand stayed off after a restart; upgrading from v1 applied only the new Make-Home default.
- Wi-Fi already on: cycle runs the sweep, leaves Wi-Fi alone.
- Wi-Fi off: cycle turns the fake Wi-Fi on, sweeps, turns it off, nothing on screen.
- Offline: Library shows its saved page; On device builds locally (also with an empty store:
  cover from BookOrbit's cache, title from the file name); Series (never saved) shows
  "Not saved on this device. Tap to connect." and Retry asks for Wi-Fi as normal.
- With the three required settings: opened the on-device book offline (no prompt), read to
  page 13 of 679, closed it. Next cycle: BookOrbit drained the close snapshot
  (`book sync done … pageStats=2`), our sweep ran, Wi-Fi went off. Back online, the server's
  home showed "Continue reading: Yumi… 2%".
- Offline restart: Library still opens its saved page (needed the capabilities fix).
- Offline tap on a book not on the device: BookOrbit's offline list says it's not on this
  device; no prompt.
- Not testable here: connect failure/timeout (the fake Wi-Fi always connects), real radio
  quietness, sleep mid-cycle, and an On device list longer than one page (the emulator has one
  book on the device; the slicing is unit-tested).
- Seen once: right after closing the book, BookOrbit's home tile said "On device 0" until its
  own on-device scan finished. BookOrbit behaviour, not ours.

## Why the quiet connect needs `enhancer_wifi_join.lua`

On the Libra Colour, wpa_supplicant's own config has no network, so `enable-wifi.sh` (and the stock
`restore-wifi-async.sh`) bring the radio up but nothing ever associates: the device log showed "radio up after
~4 s, no connection after 60 s" on every background sync. KOReader's own Wi-Fi tap works because
`NetworkMgr:reconnectOrShowNetworkMenu` scans and adds the best saved network (`settings/network.lua`) to
wpa_supplicant itself. `enhancer_wifi_join.lua` does that without UI; `enhancer_restore_wifi.sh` still waits
for the association and gets the address.

## Connecting without the scan (manual and background)

A video of the Kobo's own connect (Wi-Fi tile) showed "Connecting to Wi-Fi…" 4 s, "Scanning for networks…"
about 17 s, then "Authenticating…" with raw wpa_supplicant text in the message box
("CTRL-EVENT-REGDOM-CHANGE init=COUNTRY_IE type=COUNTRY alpha2=CA"): about 30 s in all. KOReader's flow scans
first, then adds one saved network and waits on it. `enhancer_wifi_join.lua` skips the scan: it adds every
saved network to wpa_supplicant (`addSaved`) and lets wpa_supplicant scan and join on its own, polling
`getCurrentNetwork` for up to 20 s. `NetworkMgr:reconnectOrShowNetworkMenu` is wrapped to try this first
(and to show no "Authenticating…" box); if it doesn't connect, KOReader's own code runs unchanged. The
background sync uses `addSaved` at 4 s and the scan-based `run` as its fallback.

## New Kobo: no saved network, wrong password (added with the Clara Colour)
- **No saved network.** A Kobo nobody has connected has nothing to reconnect to. The Home Wi-Fi tile then asks the way
  KOReader's Network menu does (interactive, so it lists the networks in range), and the background sync does not try
  (`Policy.decide`: `saved_networks == 0` waits, reason `no_saved_network`).
- **Wrong password** (`enhancer_wifi_password.lua`). KOReader counts only plain "disconnected" events as failed
  attempts (four, ten seconds apart) and ends with "Failed to authenticate". The supplicant reports a wrong key outright
  (`reason=WRONG_KEY`, "pre-shared key may be incorrect"), so that ends the attempt at once and the message names the
  problem. KOReader saves a typed password before knowing it works: a password that was new in the attempt is forgotten
  when it fails; a long-saved one is kept and the message says to forget and re-enter it.
- **Diagnostics** (`enhancer_wifi_diag.lua`): before a failed attempt is torn down, crash.log gets the supplicant's state,
  whether the saved network was seen (channel and signal), the configured networks and flags, and the driver's last messages.
- **Menu tab.** With BookOrbit's button first, KOReader's top menu opened on BookOrbit's tab on a device that had never used
  the menu, and that tab goes to BookOrbit, so the menu never showed. Taps in the middle and right of the top now open the
  next tab; the far left stays BookOrbit's (`enhancer_menubar.lua`).

