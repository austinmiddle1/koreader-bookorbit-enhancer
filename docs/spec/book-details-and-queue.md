# Book details for every book, and a download queue

**Goal.** Every book in the library opens to its full page offline (description, publisher, pages, language,
ISBN, genres, formats and sizes, read status), everything on that page works except opening the book, and
the Download button becomes **Queue download**: the book downloads on a later background sync. Mark as
read, Want to read and the other status actions work offline and are sent on the next sync.

**What the server gives** (measured on the test server): `GET .../catalog/books/<id>` returns one book's
page in 4 to 8 KB (about 0.01 s server time), including a "similar books" list, per-file download URLs and
signed selection tokens. The list endpoints carry none of the description fields, and the bulk manifest has
files but no description. So details cost one request per book; after the first fill only books whose
`updatedAt` changed are fetched again.

## Parts, in build order

1. **Details store** (`enhancer_details.lua`, `enhancer_details_plan.lua`): `cache/enhancer/details.sqlite3`,
   outside the catalog file because the catalog is replaced on every sync. One row per book (id,
   updatedAt, stripped JSON). Stripped = the page's own fields and each file's id, format, role, size, hash,
   device path; no download URLs, selection tokens or similar-books list (they expire or are per request,
   and are never used from the store). Scoped to the account; "Clear library copy" clears it.
   Filled by `enhancer_details_sync.lua` after the library copy: only books that are new or changed, in
   batches of 5 per subprocess, at most 150 per background sync (all of them on Download everything),
   resuming where the last one stopped.
2. **Offline page.** `loadBookDetail` builds the page from the store when BookOrbit has no cached page
   and the server can't be reached (offline, or Wi-Fi up with the server down), and shows it as "Offline
   cache". Online it is unchanged. Such a page is never saved into BookOrbit's own detail cache.
3. **Queue.** On a book not on the device that is offline, the primary button reads "Queue download"
   (queued books: "Queued · tap to cancel"). The queue (`enhancer_queue.lua`, in the plugin's settings,
   per account) holds book id, file id, format, size, title. It runs after the library copy in the
   background sync, through BookOrbit's own download (`Catalog:downloadFile` with a silent reporter, so the
   book is linked, `catalog_downloaded_variants` is written and Home sees it on the device): fresh detail
   first (new selection token), skip if the file exists, free-space check, at most 3 books or 150 MB per
   sync, battery above 30% or charging, retry with backoff (1, 4, 12 h), drop on 404 or after 5 tries.
   A queue list in Settings > Enhancer; "N queued" there. Online, Download downloads at once as
   before.
4. **Status actions offline.** `Mark as read / unread` and a new `Want to read` row write the catalog row
   at once (lists and Home follow) and queue the change (`pending_status` per book, last one wins); the
   background sync sends it with `catalogSetReadStatus`. A server answer that disagrees wins on the next copy.

## What is built (all four parts)
Files: `enhancer_details*.lua` (store, fill), `enhancer_book_page.lua` (page wraps), `enhancer_queue*.lua`
(storage, rules, runner), `enhancer_status_sync.lua`. Health part "book page". Settings > Enhancer
shows "N books to download" (tap: list, Clear queue) and "N status changes". Emulator verb: `book <id>`.
Offline, a page from the store has no Download options row; star ratings are shown at once and queued like
statuses (`pending_rating`, sent by the sync; the stored page keeps the new rating); Mark as read / Want to read / the status sheet are queued. A change still
waiting is written into every new library copy, so it never flips back before it is sent.

Offline lists: BookOrbit refused books not on the device (a toast, dimmed covers, "Books on this device
open"). With the store, tapping or long-pressing any book opens its page, nothing is dimmed, and the band
reads "Tap a book for its page" (wraps on `listRun`, `listEnv`, `listOfflineBand`, `showBookActionSheet`).
A page from the store always reads "Offline cache" (wrap on `showBookDetail`), even with Wi-Fi up and the
server down. Online, a book still queued shows the normal Download (it downloads at once; the runner then
finds it on the device and drops the entry). Known quirk: a series page's "Start book 1" button opens the
book's page when the book isn't on the device.

Bulk downloads offline: every "Download" that BookOrbit routes through `confirmBulkSource` (the author page's
Download all, selection mode, current page) asks "Queue N books (size) to download on later syncs?" and queues
the books not on the device or already queued, from the stored pages (a filter such as an author is answered
by the library copy). Online it is BookOrbit's own bulk download. At 3 books per sync a big queue takes many
syncs; raise `Plan.MAX_BOOKS` in `enhancer_queue_plan.lua` if that is too slow.

## Settings > Enhancer
One category in BookOrbit's Settings holds everything the plugin does (`enhancer_bo_settings.lua`, features in
`enhancer_features.lua`, keys and defaults in `enhancer_config.lua`):
- **Features**, each a switch: Offline library, Offline book pages and queue (needs the offline library),
  Reading panel, Light sheet, Plain Home tiles, Faster Wi-Fi connect, BookOrbit first in the menu bar. The
  book pages, reading panel, light sheet and tiles read their switch each time they run, so they change at
  once. The offline library, Wi-Fi and menu bar parts are wrapped at startup: their rows say "applies after
  a restart", and Health reports "turned off in Settings". The kill switch file still turns everything off.
- **Queued downloads**: "N books queued" (opens the queue page: tap a book to take it off, Clear the queue),
  Download the queue now (every due book, ignoring the per-sync limits and the charging rule; Stop works),
  Books per sync (1, 3, 5, 10, all), Size per sync (50, 150, 500 MB, all), Only while charging, Minimum
  battery (20, 30, 50), Store book pages while syncing.
- The older sections stay: Library copy, Background sync, Covers, Clear, Health.

## Decisions to revisit
- Primary file only, in BookOrbit's delivery-preference variant; no per-file choice when queueing.
- 150 details per sync, 3 books per sync: both are constants, easy to raise.
- Similar books: only their ids are stored (`similarIds`, at most 12, kept by `Plan.strip`). The offline page rebuilds the
  shelf from the library copy in the stored order (`BookPage.detailFor` sets `relatedSections`, which BookOrbit's own page
  code draws), so covers and titles come from what is already on the device. BookOrbit shows the shelf only for books
  that have genres or tags. Pages stored before this was kept have no `similarIds`; `Details.have` reports them with no
  version so the next syncs fetch them again (150 a sync) and they keep answering meanwhile.
