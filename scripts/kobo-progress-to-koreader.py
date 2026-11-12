#!/usr/bin/env python3
"""Carry reading progress from the stock Kobo reader over to KOReader.

Reads the Kobo's own database (a COPY of .kobo/KoboReader.sqlite; the original is never opened) and, for each
book you have started, writes KOReader's per-book file (<book>.sdr/metadata.<ext>.lua) with the position as a
percentage and the reading status. KOReader opens the book at that spot. The Kobo stores whole percents, so
the spot can be a few pages off in a long book. An existing KOReader file is never overwritten.

IMPORTANT: KOReader (v2026.03) does NOT jump to a percent-only file: the book opens at the start and the file is
rewritten. What it restores is `last_xpointer`, an exact spot in the text. So this script only gets the list and the
percents right; to make a position that works, open each book in the emulator and let KOReader compute it:
  1. copy the book to a temp folder; in the emulator send `setpos <path> <percent>` through the devinput file
     (enhancer_devinput.lua): it opens the book, goes to the percent and closes it, so KOReader writes a file with
     last_xpointer;
  2. copy last_xpointer, percent_finished and cre_dom_version from that file into the book's file on the Kobo
     (with summary status "reading").
That is how the Clara Colour's books were done; the percent-only files this script writes are replaced by those.

usage: kobo-progress-to-koreader.py --db COPY.sqlite --root /run/media/you/KOBOeReader [--dry-run]
Writes a list of what it made to <root>/.adds/koreader/enhancer-progress-import.txt (to undo: delete those files).
"""
import argparse, os, sqlite3, sys, urllib.parse

def lua_string(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--db', required=True)
    ap.add_argument('--root', required=True, help='the Kobo mount (where /mnt/onboard is)')
    ap.add_argument('--dry-run', action='store_true')
    args = ap.parse_args()

    con = sqlite3.connect('file:%s?mode=ro' % args.db, uri=True)
    rows = con.execute("""select Title, ContentID, ___PercentRead, ReadStatus, DateLastRead from content
        where ContentType=6 and ContentID like 'file://%' and (ReadStatus in (1,2) or ___PercentRead > 0)
        order by DateLastRead desc""").fetchall()
    made, skipped = [], []
    for title, content_id, percent, status, last in rows:
        path = urllib.parse.unquote(content_id[len('file://'):])          # /mnt/onboard/<file>
        if not path.startswith('/mnt/onboard/'):
            skipped.append((title, 'not on the main storage')); continue
        real = os.path.join(args.root, path[len('/mnt/onboard/'):])
        if not os.path.isfile(real):
            skipped.append((title, 'file not found')); continue
        stem, ext = os.path.splitext(real)
        sidecar_dir = stem + '.sdr'
        sidecar = os.path.join(sidecar_dir, 'metadata%s.lua' % ext)
        if os.path.exists(sidecar):
            skipped.append((title, 'KOReader already has progress for it')); continue
        fraction = 1.0 if status == 2 else max(0.0, min(1.0, (percent or 0) / 100.0))
        state = 'complete' if status == 2 else 'reading'
        modified = (last or '')[:10] or '1970-01-01'
        body = '-- we can read Lua syntax here!\nreturn {\n' \
               '    ["doc_path"] = %s,\n    ["last_percent"] = %s,\n    ["percent_finished"] = %s,\n' \
               '    ["summary"] = {\n        ["modified"] = %s,\n        ["status"] = %s,\n    },\n}\n' % (
                   lua_string(path), repr(fraction), repr(fraction), lua_string(modified), lua_string(state))
        made.append((title, percent, state, sidecar))
        if not args.dry_run:
            os.makedirs(sidecar_dir, exist_ok=True)
            with open(sidecar, 'w') as f: f.write(body)
    for title, percent, state, sidecar in made:
        print('%s  %s%%  %s' % ('would write' if args.dry_run else 'wrote', percent, title[:60]))
    for title, why in skipped:
        print('skipped: %s (%s)' % (title[:60], why))
    if made and not args.dry_run:
        log = os.path.join(args.root, '.adds', 'koreader', 'enhancer-progress-import.txt')
        with open(log, 'w') as f:
            f.write('\n'.join(m[3][len(args.root):] for m in made) + '\n')
        print('list of files written: %s' % log)
    if made and not args.dry_run:
        print('NOTE: KOReader ignores percent-only files; see the note at the top of this script.')
    print('%d book(s) %s, %d skipped' % (len(made), 'to write' if args.dry_run else 'written', len(skipped)))

if __name__ == '__main__':
    sys.exit(main())
