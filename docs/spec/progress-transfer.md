# Carrying reading progress from the stock Kobo reader to KOReader

**Problem.** A Kobo that has been used with the stock reader keeps its progress in `.kobo/KoboReader.sqlite` (whole
percents per book). KOReader keeps its own per-book file next to the book (`<book>.sdr/metadata.epub.lua`). Moving a
Kobo to KOReader should keep the reading positions.

**First attempt, and why it failed.** The obvious file (`last_percent` and `percent_finished` set from the Kobo's
percent) parses fine, and KOReader reads it, but it does **not** jump there: in KOReader v2026.03 the book opens at the
start and the file is rewritten. The only thing KOReader restores is `last_xpointer`, an exact spot in the book's text.
A file that merely loads is not a file that works; the first version was only checked for the former.

**What works.** KOReader computes the spot itself. For each book:
1. copy the book to a temp folder and, in the emulator, send `setpos <path> <percent>` through the devinput file
   (`enhancer_devinput.lua`): it opens the book, goes to the percent and closes it, so KOReader writes a file with the
   real `last_xpointer`, `percent_finished` and `cre_dom_version`;
2. write those three fields, plus `summary.status = "reading"`, into the book's file on the Kobo.

The Kobo stores whole percents and lays pages out differently, so a spot can be a few pages off. DOM positions don't depend
on fonts or margins, so they survive layout changes. Existing KOReader files are never overwritten.

**Duplicates.** Books downloaded later from BookOrbit are byte-identical copies of sideloaded ones at a different path, so the
progress is copied to each copy (matched by file hash) before the old copy is removed.

**Tools.** `scripts/kobo-progress-to-koreader.py` lists the started books and their percents from a *copy* of the Kobo's
database (never the original); its header describes the emulator step.
