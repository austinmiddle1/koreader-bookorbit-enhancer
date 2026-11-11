# Local catalog: one compact copy of the library, lists built on the device

**Why.** The offline cache (`offline-cache-and-settings.md`) saves each list under the exact request
that asked for it: about 600 small files for a 531-book library (3.5 MB of data, roughly 12 MB on the
Kobo's FAT32 disk), about 600 requests to fill, keys that break when the screen rotates or the view
changes, and nothing offline for a sort or filter that wasn't pre-fetched. That was a stopgap.

**What instead.** Keep the *books* (and the Series / Authors entries) once, in one SQLite file, and answer
BookOrbit's list requests from it when offline. About 30 requests to fill (about 6 for a change check +
refresh), under 1 MB for this library (about 15 MB for 30,000 books), no per-file overhead.

Reviewed with the advisor; this is its recommended shape.

## What the server gives us (read from BookOrbit v3.6.0, `koreader-catalog.service.ts`, `opds-book.service.ts`)
- **A book list item** (`KoreaderCatalogBookListItem`): `id, title, authors[], seriesId, seriesName, seriesIndex,
  progressPercentage, lastReadAt, readStatus, formats[], hasCover, thumbnailUrl, detailUrl, addedAt, updatedAt`.
  Enough to draw every list. Pages are at most 100; `offset` (with `size`) starts a page anywhere.
- **Sorts**: `title, author, recently_added, recently_updated, recently_read, series`, each `asc|desc`. They are plain
  `ORDER BY`s in Postgres: `title ASC NULLS LAST, id ASC`; `author` is `primaryAuthorSortName` (not in the item),
  then title, then id; `series` is `seriesName`, then the series position, then id; `recently_added` is
  `addedAt DESC, id ASC`; `recently_read` is `userBookStatus.updatedAt` (not in the item).
- **Jump buckets** (`buckets=1`, title and author sorts only): per letter, the offset of its first book in the
  filtered, sorted set. The letter is `upper(first char of unaccent(btrim(key)))` if A-Z, else `#`.
- **Filters** on the books call: `seriesId` / `series`, `author` (by name), `readStatus` (reading = reading,
  rereading, on_hold; finished = read, skimmed, abandoned), `format`, `ids`, `libraryId`, `collectionId`,
  `smartScopeId`, `q`.
- **Summaries**: `seriesSummary = { total, finished, reading }` (counts of the filtered set; trivial to
  compute). `authorSummary` = the author's description, years and photo, from the authors table: **not derivable
  from books** (see "Left out").
- **Series / Authors lists** (`sections/series|authors`, `size` up to 100, `offset`/`page`, sort `name|name_desc|books`,
  filter `reading|finished`): entries with previews and counts, plus `buckets`.
- **Change signals**: there is no "changed since" call. `libraryVersion` only comes back from other calls.

## Design
1. **Store entities, not responses.** `books`: the server's item as a JSON blob, plus indexed columns for what is
   filtered or sorted (`id`, `series_id`, `read_bucket`, `added_at`, `updated_at`, the rank columns below).
   `book_authors` (author name to book id) for the author filter. `entries`: Series / Authors / Shelves rows as
   blobs, in server order, with their A-Z buckets. A `meta` table: schema version, last probe, last walk.
2. **Ranks, not collation.** Walk the whole library three times, `sort=title`, `sort=author`, `sort=series`
   (ascending, size 100, `buckets=1` on the first page), and store each book's position per sort. Then the server's
   exact order (Postgres collation, author sort names, series positions) is stored, never re-implemented.
   Descending is the ascending order reversed (it differs from the server only between books with identical
   sort keys). Date sorts come from the columns, with the server's tie-break (`id ASC`).
3. **Letters for free.** The first walk's buckets say where each letter starts, so each book's letter (per
   sort) follows from its rank. Buckets for any subset (a series, a filtered Library) are the first position of
   each letter within that subset, in order, which is what the server computes.
4. **Answer through BookOrbit's own offline fallback.** `fetchBookPage` and `listFetchCompleteSeries` already ask
   `listSavedPage(query, err)` with the fully built query when the server isn't reachable. We answer that from the
   catalog (so the "Offline - saved" band, paging and everything else work unchanged, and it also covers "Wi-Fi
   is up but the server isn't"). Anything the catalog can't answer returns nil, falling through to the old saved
   pages, then to "Not saved". Sections have no such fallback, so `fetch` keeps its note and takes its data from the
   catalog.
5. **Offline only.** Online still shows the server's answer (so progress is current, and the server is the test
   oracle for the catalog).
6. **Sync: probe, then walk if changed.** One request (`sort=recently_updated&order=desc&size=1`) gives `total` and the
   newest `updatedAt`. Unchanged: do nothing but refresh progress. Changed (or a day old): re-walk, tagging rows with
   the run id and deleting older rows only when the walk completes (so deletions and interrupted runs are safe).
   Every sync also fetches one `recently_read` page, so progress stays fresh. About 3 walks of 6 requests, the
   Series and Authors lists (about 6), and the three shelves.
7. **Covers** are picked from the catalog rows (no separate scan), as now.

## What it answers, and what it leaves out
| Request | Answer |
| --- | --- |
| Library, any sort and direction, any page/offset/size, buckets | yes |
| `readStatus`, `format`, `ids` (On device, Reading) | yes (Reading ordered by `lastReadAt`, close to the server's `updatedAt`) |
| Series page (`seriesId` / `series`) with `seriesSummary` | yes |
| Author page (`author`) | books yes; `authorSummary` is `null` (no description or photo offline) |
| Series and Authors lists, `name` asc/desc, buckets, paging | yes; `books` sort and the reading/finished filters fall through |
| Libraries, Collections, SmartScopes shelves list | the lists yes; the books *inside* a shelf fall through (no membership stored) |
| search (`q`) | falls through (not stored) |

"Falls through" = the old saved-page store, then "Not saved on this device". Reading progress and read status are
as old as the last sync.

## Modules
- `enhancer_catalog_query.lua`: **pure**; given a store interface, builds the page bodies (filter, order by rank,
  slice by offset/size, `total`, `hasNext`, `hasPrevious`, buckets, `seriesSummary`), exactly as the server shapes
  them. Unit-tested with busted against a small in-memory store.
- `enhancer_catalog_store.lua`: SQLite (`lua-ljsqlite3`): schema, write a walk, probe, the query primitives. Opened,
  written and closed in the parent process only, never across a `runInSubprocess` call.
- `enhancer_catalog_sync.lua`: the walks and the probe, run inside the existing background sync; the cover picker.
- Hooks: answer `listSavedPage`; serve sections.
- A dev-only compare (emulator): send the same request to the server and to the catalog and diff id order, `total`,
  `hasNext`, buckets and summaries.

## Verification plan
Compare, server vs catalog: Library pages and rail jumps (title, author), every sort both ways, Reading, On device,
a multi-book series, an author with several series, a series with more than 100 books if there is one, the Series
and Authors lists with their letter jumps, a `readStatus` and a `format` filter, `ids`. Then offline in the
emulator: the same screens, plus Wi-Fi up with the server unreachable.

## After it passes: delete, don't layer
`enhancer_prefetch_lists.lua` (the per-list prefetch), `enhancer_bookstore.lua` and the offline On device builder
(the catalog answers `ids=`), the saved-lists limit and its menu entry if nothing else needs them, and the
"Download everything" list part (it becomes "sync the catalog now" plus covers).

## Open questions to settle while building
- Does `buckets=1` on page 1 of an unfiltered walk give whole-library buckets? (Read: yes, "the filtered set".)
- Section `books` sort and filters: worth a ranked walk each, or leave out? (Leaving out for now.)
- Will tied sort keys ever make descending differ visibly? (Checked by the compare.)
- Does `libraryVersion` from the sweep (in `BookOrbitStateManager`) make a free second change signal?

## Built (status)

Implemented and verified in the emulator on the 531-book test library:

- `catalog.sqlite3` is ~737 KB (the per-list files were ~12 MB on disk). One full walk takes ~15 s;
  with nothing changed a sync is one probe request plus a refresh of the 100 most recently read books.
- Five walks store the server's own orders as ranks: title asc, author asc and desc, series asc and
  desc. Descending orders are stored, not derived, because the server's `desc` is not the ascending
  order reversed (NULLS LAST and tie-breaks differ).
- Compare harness (`catalog compare` dev command): 187 requests (every sort both directions, buckets
  and rail jumps, status/format/ids filters, series and author pages with summaries, search for books,
  authors and series, Series/Authors lists with paging and jumps) give identical answers, 0 differences.
- Search offline: BookOrbit's three consecutive "Searching..." fetches (authors, series, books) are
  recognised in `enhancer_bookorbit_hooks.lua` and answered from the catalog; `listSearch` counts as a
  read path, so it never prompts for Wi-Fi. Matching is case- and accent-insensitive substring on title,
  any author, series name.
- Offline book lists come from the `listSavedPage(query, err)` fallback (the catalog first, then any page
  BookOrbit saved itself); Series/Authors lists and shelves from the `fetch` wrapper.
- Every background sync walks the whole library again (`enhancer_prefetch.lua`, ~15 s emulator, ~18 s on
  the Kobo), not only when the probe sees a change: a probe can miss edits that don't touch the top
  `updatedAt`. Covers can still be switched off separately. The dev command `catalog syncquick` keeps the
  probe-only path.
- The same options live in BookOrbit's own Settings page as an "Offline & library" group
  (`enhancer_bo_settings.lua`): it adds to BookOrbit's local CATEGORIES/GROUPS/BODIES tables, found
  through function upvalues, and wraps `Settings.open` so `enh_*` taps reach us. If the tables aren't
  found it logs and the group is missing; Tools > BookOrbit Enhancer still has everything.
- Removed: `enhancer_prefetch_lists.lua`, the "Saved lists to keep" setting, the ListCache tuning.
  "Clear library copy…" removes the catalog and old saved list files.

Left out (falls through to BookOrbit's own behaviour): author photos/descriptions, collection and
SmartScope contents, library shelves' contents, Series/Authors "books" sort and status filters.
- On device offline is built from the catalog too (ids filter), with a title-from-file entry
  (`enhancer_local_book.lua`) for a book the catalog doesn't have. The old per-book store
  (`enhancer_bookstore.lua`, `cache/enhancer/books.lua`) is gone. After a successful sync the cover step
  picks its books from the catalog instead of asking the server again.
