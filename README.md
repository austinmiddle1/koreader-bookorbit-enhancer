# KOReader BookOrbit Enhancer

A KOReader plugin plus a few userpatches that make a Kobo (Libra Colour) running KOReader
feel like the stock Kobo experience, with [BookOrbit](https://github.com/bookorbit/bookorbit)
as the home screen. KOReader and the BookOrbit plugin stay unmodified.

**Status:** in daily use on a Kobo Libra Colour (KOReader v2026.03, BookOrbit v3.6.0).

## What it does
- **Background sync.** Every 15 to 120 minutes Wi-Fi comes on quietly, BookOrbit syncs, the library copy
  and covers are refreshed, and Wi-Fi goes off again. Nothing appears on screen.
- **Fast Wi-Fi connect.** The channel of each saved network is remembered, so connecting scans one channel
  instead of all of them (a few seconds instead of about 30), for manual connects too.
- **Offline library.** One small SQLite copy of the library answers the Library, Series, Authors, shelves,
  On device and search screens with no connection, in the server's own order.
- **Every book opens offline.** Each book's page (description, pages, formats, status) is kept on the device,
  so books not on the Kobo open too; their Download button becomes **Queue download**, and the queue downloads
  on a later background sync. Mark as read, Want to read and the other statuses work offline and are sent on
  the next sync.
- **Book requests.** Sign in once (the password isn't stored), then search for a book that isn't in the library,
  request it, and follow its progress from the Kobo. Settings > Enhancer > Book requests, or the Book requests
  widget on Home (Customize > Add widget > Library).
- **BookOrbit as home**, at startup and after closing a book, with pages you can add, delete, rename and
  reorder, a default layout, and tiles that all share one style.
- **Reading panel.** Tapping the top or bottom of a book opens one Kobo-style panel in place of KOReader's
  two menus: back to the library, search, light, text settings (size, spacing, margins, font), a progress
  bar to jump with, time left. KOReader's full menus stay one tap away.
- **Compact light sheet** with brightness and warmth, from the bottom edge, everywhere KOReader would
  show its frontlight dialog.
- **Settings where you expect them.** An "Enhancer" group and an "Exit" page in BookOrbit's own
  Settings; the same options under Tools > BookOrbit Enhancer.
- BookOrbit's button first in KOReader's menu bar; in a book it goes back to BookOrbit.

Everything is done by wrapping KOReader's and BookOrbit's functions at run time; if a wrap's target is
missing, that feature logs a line and switches itself off. Specs for each part are in `docs/spec/`.

## Development
Expects these checkouts next to this repo:

```
../koreader/    KOReader at v2026.03 (built with ./kodev build)
../bookorbit/   BookOrbit at v3.6.0
```

- `scripts/emu.sh -b` runs the KOReader emulator with this plugin, BookOrbit and `patches/` linked in.
- `scripts/shot.sh` and `scripts/tap.sh x y` screenshot and drive the emulator.
- `scripts/lint.sh` runs luacheck with KOReader's config; `~/.luarocks/bin/busted tests/` runs the unit tests.

## On the Kobo
Turn on KOReader's SSH server on the Kobo (Network menu), add your public key to
`settings/SSH/authorized_keys` there, then put `KOBO_HOST=<its IP>` in `local.env` (git-ignored).
- `scripts/deploy.sh --backup` saves the Kobo's KOReader settings and history first (do this once).
- `scripts/deploy.sh` lints, tests and copies the plugin; restart KOReader to load it. `--usb` works
  without SSH.
- `scripts/pull-log.sh` fetches the log and shows the `[enhancer]` lines.
- Panic button: an empty file named `enhancer.disabled` in the KOReader folder turns the plugin off.

See `CLAUDE.md` for details.

## Devices
Built and tested on the Kobo Libra Colour. The Kobo Clara Colour is the same MediaTek platform (same Wi-Fi scripts,
frontlight and warmth, battery and 300 ppi colour screen) with a smaller screen (572 dp wide, 772 dp tall against the
Libra's 674 by 896) and no page-turn buttons or rotation sensor; every screen was checked at its size in the
emulator (`EMU_SIZE=clara3q`). Both get the four-column Home. Each Kobo needs KOReader (the version in CLAUDE.md), the
BookOrbit plugin and its own sign-in, Wi-Fi networks and book-request sign-in; `scripts/deploy.sh --usb` puts the
Enhancer on either.
