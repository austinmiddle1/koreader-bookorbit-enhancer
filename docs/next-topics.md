# Next topics

## 1. More information per book, and unsaved books you can open (to discuss, not started)

Idea: open a book that is in the BookOrbit library but not on the device, read its description and other
details, and queue the download from there.

To settle first:
- What to store per book in the library copy beyond today's list fields: description, publisher, published
  date, page count, language, tags, ISBN, series position, file size and format. What the server returns, and
  how much space that adds for a large library.
- Where the details come from: the list endpoints don't carry a description, so it is either one extra request
  per book (on demand, cached) or a bulk fill during sync.
- The "unsaved book" screen: cover, description, details, a Download button that queues the file and works
  offline (queued until the next sync).
- How it fits with BookOrbit's own book detail page, which already exists online.
