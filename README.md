# KOReader BookOrbit Enhancer

A KOReader plugin plus a few userpatches that make a Kobo (Libra Colour) running KOReader
feel like the stock Kobo experience, with [BookOrbit](https://github.com/bookorbit/bookorbit)
as the home screen. KOReader and the BookOrbit plugin stay unmodified.

**Status:** phase 1 (background Wi-Fi sync, offline home page) built and tested in the emulator;
not yet tried on the Kobo.

## Planned for v1
- Background Wi-Fi sync that never takes over the screen
- BookOrbit as the home screen, at startup and after closing a book
- A settings button on the BookOrbit page
- A quick-settings panel: brightness, warmth, Wi-Fi, sync now
- A simplified in-book menu, with an "Advanced" entry to KOReader's full menus
- The BookOrbit home page works offline, without needless Wi-Fi prompts

## Development
Expects these checkouts next to this repo:

```
../koreader/    KOReader at v2026.03 (built with ./kodev build)
../bookorbit/   BookOrbit at v3.6.0
```

- `scripts/emu.sh -b` runs the KOReader emulator with this plugin, BookOrbit and `patches/` linked in.
- `scripts/shot.sh` and `scripts/tap.sh x y` screenshot and drive the emulator.
- `scripts/lint.sh` runs luacheck with KOReader's config.
## On the Kobo
Turn on KOReader's SSH server on the Kobo (Network menu), add your public key to
`settings/SSH/authorized_keys` there, then put `KOBO_HOST=<its IP>` in `local.env` (git-ignored).
- `scripts/deploy.sh --backup` saves the Kobo's KOReader settings and history first (do this once).
- `scripts/deploy.sh` lints, tests and copies the plugin; restart KOReader to load it. `--usb` works
  without SSH.
- `scripts/pull-log.sh` fetches the log and shows the `[enhancer]` lines.
- Panic button: an empty file named `enhancer.disabled` in the KOReader folder turns the plugin off.

See `CLAUDE.md` for details.
