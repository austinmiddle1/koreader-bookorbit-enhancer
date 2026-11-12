# BookOrbit Enhancer for KOReader

[![CI](https://github.com/austinmiddle1/koreader-bookorbit-enhancer/actions/workflows/ci.yml/badge.svg)](https://github.com/austinmiddle1/koreader-bookorbit-enhancer/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)
![KOReader v2026.03](https://img.shields.io/badge/KOReader-v2026.03-informational)
![Lua](https://img.shields.io/badge/Lua-5.1%20%2F%20LuaJIT-2C2D72)

A KOReader plugin that makes a Kobo e-reader feel like a polished, **offline-first** reading appliance for a
self-hosted [BookOrbit](https://github.com/bookorbit/bookorbit) library: the whole library browsable and every book
openable with no connection, downloads queued for the next sync, books requested from the e-reader itself, and a
Kobo-style reading UI in place of KOReader's stacked menus.

KOReader and the BookOrbit plugin stay **unmodified**: everything here is added by wrapping their functions at run time.

![Home, an offline book page with Queue download, and the reading panel](docs/images/overview.png)

## What it does

| | |
|---|---|
| **Offline library** | One small SQLite copy of the library answers Library, Series, Authors, shelves, On device and search with no connection, in the server's own order. |
| **Every book opens offline** | Each book's page (description, pages, formats, status, similar books) is kept on the device. Books that aren't on the Kobo open too, and their button becomes **Queue download**: the queue downloads on a later background sync, within limits you set. Mark as read, Want to read and star ratings work offline and are sent on the next sync. |
| **Quiet background sync** | Every 15 to 120 minutes Wi-Fi comes on without a prompt, BookOrbit syncs, the library copy and covers refresh, queued books download, and Wi-Fi goes off again. Nothing appears on screen. |
| **Fast Wi-Fi connect** | The channel of each saved network is remembered, so connecting scans one channel instead of all of them: a few seconds instead of about 30, for manual connects too. A wrong password is reported by name instead of looping for minutes. |
| **Book requests** | Search for a book that isn't in the library, request it, and follow it from the Kobo (covers, status, progress, cancel). There is a Home widget showing what is ready. |
| **Reading panel and light sheet** | Tapping the top or bottom of a book opens one Kobo-style panel (text size, spacing, margins, fonts, chapter and position jumps, progress bar); the compact light sheet has draggable brightness and warmth bars with Min and Max. KOReader's full menus stay one tap away. |
| **Home and settings** | BookOrbit as the home screen with pages you can add, rename and reorder; an **Enhancer** group inside BookOrbit's own Settings with a switch for every feature. |

<table>
<tr>
<td width="25%"><img src="docs/images/book-requests.png" alt="Requesting a book: search results with covers"></td>
<td width="25%"><img src="docs/images/settings-features.png" alt="Settings: a switch for every feature"></td>
<td width="25%"><img src="docs/images/settings-queue.png" alt="Settings: queued downloads and their limits"></td>
<td width="25%"><img src="docs/images/light-sheet.png" alt="The light sheet: draggable bars, Min and Max"></td>
</tr>
<tr>
<td align="center">Request a book</td>
<td align="center">A switch per feature</td>
<td align="center">Queue limits</td>
<td align="center">Light sheet</td>
</tr>
</table>

## How it works

- **Wrap, don't fork.** Every change is a wrapper around a KOReader or BookOrbit function. Each wrap checks that its target
  exists and runs under `pcall`, so a version mismatch logs one line and switches that feature off instead of breaking the
  reader. A **Health** page lists which parts are active and why any is off, and an empty `enhancer.disabled` file in the
  KOReader folder turns the whole plugin off.
- **Local data, planned in pure Lua.** The library copy (`catalog.sqlite3`) and the per-book pages (`details.sqlite3`) are
  SQLite files; what to fetch, what to download, how a request is built and when to retry are small pure modules
  (`*_plan.lua`) with unit tests, separate from the code that touches the network or the screen.
- **Offline writes are queued, not lost.** Downloads, read status and ratings made offline are stored per account and sent
  by the next sync; a change still waiting is written into every new library copy so it never flips back first.
- **Book requests without storing a password.** The plugin signs in to BookOrbit's web API as a "native" client, keeps only
  the session tokens, refreshes on a 401 rather than trusting the device clock, and never logs a token.
- **Built to be driven.** The KOReader emulator takes commands through a file (tap, drag, type, open a book, run a sync,
  go offline), so every screen was screenshotted and checked, at the Kobo Libra Colour's size and the Clara Colour's.

A few of the more interesting problems are written up in the specs: why KOReader ignores a percent-only progress file and
how positions were computed instead ([progress transfer](docs/spec/progress-transfer.md)), why a fresh Kobo's top menu
bounced straight back to BookOrbit, and how a wrong Wi-Fi password is recognised from the supplicant's own events
([Wi-Fi](docs/spec/phase-1-wifi-sync-offline.md)). All specs are in [`docs/spec/`](docs/spec/).

## Install

Needs a Kobo running [KOReader](https://github.com/koreader/koreader) **v2026.03** with the
[BookOrbit](https://github.com/bookorbit/bookorbit) KOReader plugin installed and signed in (**BookOrbit v3.6.0**).

1. Download `bookorbit_enhancer.koplugin-<version>.zip` from the [latest release](../../releases/latest) and unzip it
   into the KOReader folder on the Kobo (it unpacks to `plugins/bookorbit_enhancer.koplugin/`), or copy that folder
   from this repo, or use the script below.
2. Restart KOReader. BookOrbit becomes the home screen; the first sync copies the library and covers.
3. Everything is switchable under BookOrbit's **Settings > Enhancer**.

`scripts/deploy.sh --usb /path/to/KOBOeReader` lints, runs the tests and copies the plugin to a USB-mounted Kobo
(`--backup` saves the Kobo's KOReader settings first); without `--usb` it uses SSH (`KOBO_HOST` in a git-ignored
`local.env`).

## Development

Expects checkouts of KOReader (v2026.03, built with `./kodev build`) and BookOrbit next to this repo.

```
scripts/emu.sh -b            # the KOReader emulator with this plugin and BookOrbit linked in
scripts/shot.sh              # screenshot it;  scripts/tap.sh x y [hold|swipe DIR|drag X2]  to drive it
scripts/lint.sh              # luacheck
busted tests/                # unit tests (131 specs, pure Lua)
```

CI runs luacheck and the unit tests on every push, and checks that every KOReader and BookOrbit function the plugin wraps or
calls (`scripts/wrap_targets.txt`) still exists in the pinned versions and, as an informational job, in KOReader master and
BookOrbit main. `EMU_SIZE=clara3q` runs the emulator at the Kobo Clara Colour's screen
size. `CLAUDE.md` holds the working notes (commands, rules for wrapping, dev verbs).

```
plugins/bookorbit_enhancer.koplugin/   the plugin: 47 Lua files, enhancer_*.lua (one concern each)
tests/                                 busted specs for the pure modules
docs/spec/                             one page per feature: what it does and why
scripts/                               emulator, screenshots, deploy, log pull, progress transfer
```

## Status and limits

- Used daily on a Kobo Libra Colour; checked at the Kobo Clara Colour's screen size and running on one. Both are the same
  MediaTek platform.
- It depends on KOReader and BookOrbit internals, so it is pinned to the versions above; other versions may switch parts off.
- Book requests use the web sign-in because BookOrbit's request routes aren't reachable with the plugin's own credentials.
  A request endpoint on the server's KOReader API would be the cleaner way, and needs a server change.
- Not done yet: choosing a file when queueing a book with several, and requests typed offline and sent on the next sync.

## How it was built

Built with the help of [Claude Code](https://claude.com/claude-code) (see the `Co-Authored-By` trailers in the history),
directed and tested by the author on real devices.

KOReader, BookOrbit, Kobo and Rakuten are the property of their owners; this project is not affiliated with any of them.

## License

[GNU Affero General Public License v3.0](LICENSE), the same as KOReader and BookOrbit, since this plugin runs inside
KOReader and wraps BookOrbit's code. © 2026 Austin Middleton.
