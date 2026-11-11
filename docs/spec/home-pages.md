# Modular home pages

**Problem:** BookOrbit's home board is exactly four fixed pages (Home, Insights, Library, Decor).
You can rearrange widgets, but you can't add, delete, rename or reorder pages, and the starter
presets only change which of the first three comes first.

**Goal:** add, delete, rename and reorder pages as you like, from the board's existing edit mode.
Everything is done from our plugin; BookOrbit stays unmodified (pinned v3.6.0).

## What you see
Edit mode (Home › ⋯ › Edit, as today) › **Pages** button, bottom right. Today it offers *Reset this
page* and *Reset all pages*. It now offers:
- **Add a page**: *Blank* (named "Page N" by position), or *Based on* Home / Insights / Library /
  Decor (starter widgets, fitted to the screen; a second Home becomes "Home 2"). The new page goes
  right after the one you're on, and you land on it.
- **Rename this page**: text box, up to 14 characters (the name shares the edit footer with the dots).
- **Move this page earlier / later**: swaps it with its neighbour; you stay on it.
- **Delete this page**: asks first; its widgets are gone. The last page can't be deleted.
- *Reset this page* / *Reset all pages*: as before. Reset this page restores the built-in pages'
  starter widgets (by name, so it still works after reordering) and empties a page you added.

Limits: 1 to 8 pages. The page dots and the "move widget to the next page" button follow the
real count. Changes save when you leave edit mode, like every other board edit.

## How it works (what's already true in BookOrbit)
- The saved board is already a list of `{ id, items }` pages (`BoardStore.withCustomPages`), so
  any count saves fine. What's fixed is the code reading it: `BoardStore.PAGE_COUNT = 4`,
  `PAGE_IDS`, `PAGE_NAMES`, and unknown ids being replaced by positional ones.
- Every reader (`boardPage`, footer dots, `boardFlip`, the move-to-next-page wrap-around,
  `boardEditablePages`) reads `BoardStore.PAGE_COUNT` at call time.

### Modules
- `enhancer_page_ops.lua`, pure Lua, busted tests: add / delete / move / rename on a page list,
  id generation (never reused), limits, name lookup.
- `enhancer_board_pages.lua`, the wiring:
  - **`BoardStore.PAGE_COUNT`** is driven, not constant: `#board_edit.pages` while editing,
    otherwise the saved count for this screen layout (4 if the board isn't customised). It is
    refreshed at the start of each board method that reads it.
  - **`BoardStore.pages`** replaced: keeps custom ids as saved, and stock behaviour otherwise.
  - **`pageName` / `pageNames`**: our name map first (`bookorbit_enhancer.board_page_names`, id →
    name), then BookOrbit's. Names for pages that no longer exist are dropped on save.
  - **`withCustomPages`** marks the layout as saved by us (`ep = 1`). Without that mark, a saved
    board of fewer than four pages gets the Decor page added, as stock does for boards from before
    Decor existed. With it, a Decor page you deleted stays deleted.
  - **`boardShowPagesMenu`** replaced (BookOrbit's rows plus ours); **`boardResetPage`** replaced
    (by id, not by index).
  - **`BoardStore.withPreset`**: every "start over" (first-run pick, Settings › Home › Starting
    layout, Reset Home, Reset all pages) builds its result there and persists it, so it also clears
    our names. **`boardSavePages`** drops names of pages that are gone from every screen layout.
  - **`boardMigrateLegacyShelves`** (one-time import from the old four-slot dashboard) indexes
    pages 1 to 3, so it's skipped, not crashed, when there are fewer than three.
- Every wrap checks its target exists and falls back to BookOrbit's own behaviour on any error;
  menu actions show "Couldn't change the pages." instead of throwing. With `enhancer.disabled`,
  none of it is installed.

## Things to know
- Pages are saved per screen layout (columns, and portrait or landscape), as today. Rotating the
  Kobo shows that orientation's own pages.
- Picking a starter layout again (Settings › Home) wipes your custom pages and names. That's
  BookOrbit's existing "start over".
- If you turn the Enhancer off, stock BookOrbit shows four pages: your first four, or your pages
  followed by empty ones (and its own Decor page last if you deleted yours). An edit there drops
  any pages beyond four. Turn the Enhancer back on before editing.

## Test plan
- busted: list operations, limits, id and name rules.
- Emulator: add a page, add a widget to it, leave edit mode, restart, still there; rename; move
  earlier and later; delete down to one page; reset this page on a reordered built-in and on a
  new page; 6 and 8 pages (check the edit footer dots); a 2-page board with `enhancer.disabled`.

## Emulator results (2026-11-10)
Tested on a customised four-page board (saved by stock BookOrbit):
- Loads as before (unmarked boards use the stock path), then Pages › Add a page › Blank: five dots,
  new page right after the current one, named "Page 5" by position; widget added; Done; restart:
  all five pages and the widget are still there; dots and chevrons follow the count (right chevron
  greyed on the last page).
- Move earlier ×3 took Decor to the front; Reset this page then restored Decor's own widgets
  (stock would have reset by position and put Home's there).
- Delete asked first, removed the page, landed on a neighbour. Added pages up to 8: the edit footer
  still fits, and Add a page says "Up to 8 pages" and is disabled. Rename (dev `text` command)
  saved and survived a restart. Reset all pages: back to four starter pages, names cleared.
- Enhancer disabled: a 5-page board shows its first four; a 1-page board is padded to four (two
  empty pages, then Decor). No errors either way.
- *Based on Home* (both Home pages draw after a restart); delete down to one page (the menu says
  why Delete and Move are unavailable, one dot, both chevrons greyed, survives a restart).
- Renamed Home, then Settings › Home › Starting layout › Stats › Replace: the name is gone.
- Not tested: the first-run starter picker with custom pages, the legacy shelf import with fewer
  than three pages (it is wrapped to skip), landscape, the on-screen keyboard (the emulator never
  showed it; the dev harness typed the name instead), and anything on the Kobo itself.

## Default layout

A fresh install gets the developer's own Home layout (four pages: Home, Insights, Library, Decor on the
four-column Libra Colour screen), shipped as `enhancer_default_board.lua` and applied once by
`enhancer_defaults.lua` when no board has been saved yet. A saved board is never replaced automatically;
Tools > BookOrbit Enhancer > "Reset Home layout…" replaces it on request.
