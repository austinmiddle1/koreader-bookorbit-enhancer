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

**Later.** Font choice, alignment, brightness and warmth sheet (reuse KOReader's frontlight widget),
bookmark and search buttons, time left, a setting to open from a middle tap as Kobo does.
