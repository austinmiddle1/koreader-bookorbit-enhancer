# Reader panel: one Kobo-style panel instead of KOReader's two

**Problem.** Tapping the top of a book in KOReader opens two things at once: a tab strip of eight icons
over long menus, and a bottom settings panel of six more tabs of small buttons (see
`shots/user.png`). Changing the text size takes a hunt through both. The stock Kobo app shows one thin bar
on top, one on the bottom, and an "Aa" sheet with a few large controls.

**What it does (slice 1).** In a reflowable book (EPUB and the like), the same top/bottom tap and swipe
zones open one panel built with BookOrbit's own widgets, so it looks like the rest of BookOrbit:

- Top bar: back to BookOrbit, title and chapter, brightness, "Aa", and "more".
- Bottom bar: previous/next chapter around a progress bar you can tap to jump, and "Page x of y".
- "Aa" sheet (replaces the bottom bar): text size (A- / A+), line spacing (Tight / Normal / Loose) and
  margins (Narrow / Normal / Wide), each live.
- "More" sheet: All KOReader menus (the stock top menu) and All reading settings (the stock bottom panel),
  so nothing is lost.
- The page between the bars stays visible; tapping it, or a page key, closes the panel (the key also turns
  the page).

PDFs and other fixed-layout books, a missing BookOrbit, an error while opening the panel, and the kill
switch all fall back to the stock menus.

**How it hooks in.** `enhancer_reader_hooks.lua` wraps `ReaderMenu` (`onShowMenu`, and the tap, swipe and
key openers) and `ReaderConfig` (`onShowConfigMenu`) at class level, because their touch zones look the
method up when the gesture fires. The stock tap opener first sends ShowConfigMenu, then onShowMenu; the
wrapper silences the first so one panel opens. "More" calls the originals with a bypass flag.

**Applying a setting.** Exactly what `ConfigDialog:onConfigChoose` does: `ConfigChange name value` (keeps
`document.configurable` and the per-book saved options in step), then the option's own event
(`SetFontSize`, `SetLineSpace`, `SetPageHorizMargins`). So the stock panel shows the same values, and they
survive closing the book.

**Panel widget.** `enhancer_reader_panel.lua`: a `MenuPage` subclass that is not full-screen and paints only
its bars, so the book re-renders live behind the "Aa" sheet.

**Light sheet.** `enhancer_light.lua`: brightness and warmth on one line each, hung from the bottom edge
(compact, the page stays visible above it). It replaces KOReader's centred frontlight dialog everywhere
(`Device:showLightDialog`: the Light gesture, BookOrbit's Light tile) and is the sun button's sheet in the
reading panel. Tap a bar to set a level, or drag along it (the level follows the finger at once; the screen redraws about eight times a second and once more when the finger lifts, `Light.enableDrag` on the sheet and on the reading panel), +/- to step 1% at a time, Min and Max to jump to the ends (Min on brightness is the dimmest it goes while on, 1%; off is the sun button or the left end of the bar), the sun to switch the light off or on. With the Light sheet switched off in Settings > Enhancer, the Light tile, the Light gesture and the reading panel's sun button all open KOReader's own frontlight dialog.

**Also in the panel.** A search button in the top bar (no bookmark button: the top-right corner tap already marks the page), time left in the bottom line (the
statistics plugin's average seconds per page), a font list in the Aa sheet (four to a page, applied live
through the `SetFont` event). In the stock top menu, the bookshelf button goes back to BookOrbit instead of
opening the "This book" sheet (that sheet is one tap away under the panel's more button).

**Table of contents and previous positions.** A contents button (list icon) in the top bar opens KOReader's
table of contents. Every jump made with the progress bar, the chapter buttons or the contents button logs the
spot you left, per book (last 6, by XPointer so a font change doesn't move them, kept in the plugin's
settings for the 40 most recently used books). Nothing shows on the page: a "Log" button on the bottom bar
lists them newest first (page, chapter, how long ago); a tap goes there and logs the spot
you left, so it can be undone the same way. "Clear this list" empties it.

**Later.** Text alignment (KOReader has no CRE option for it), a setting to open from a middle tap as Kobo does.

## Home tiles (not part of the panel)

BookOrbit's Home draws the clock and Continue reading tiles with a dark ink fill, which looks inverted next
to the other tiles. `enhancer_board_tiles.lua` draws them like the rest: the tile gets the default chrome, and
while those two widgets draw, the gray levels trade places with their mirrors so their white content turns
dark. Setting `plain_tiles` (Tools > BookOrbit Enhancer) switches it off.

**Contents search button.** KOReader's contents screen has its options menu behind a hamburger at the top
left; the way to search the contents is inside it. The button is now a magnifying glass that opens the
search (tapping it again, while a search is active, restores the full contents); holding it opens the
original options menu (expand, collapse, page numbers). Wrap on `ReaderToc:onShowToc` in
`enhancer_reader_hooks.lua`, gated by the reading panel setting.
