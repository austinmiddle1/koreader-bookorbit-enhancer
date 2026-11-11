# Unneeded Wi-Fi prompts on the BookOrbit home page

**Problem:** many BookOrbit home-page taps ask to turn on Wi-Fi even when the answer is
already on the device. "On device" doesn't open at all without Wi-Fi.

## Cause (BookOrbit v3.6.0)

- `BookOrbitCatalog:runConnected(fn)` (`bookorbit_catalog.lua:924`) wraps work in
  `NetworkMgr:runWhenConnected`, which prompts for Wi-Fi and drops the action if you say no.
  22 call sites use it, including `loadBooks`, so every list opened from the home page asks first.
- `loadOnDevice` (`bookorbit_catalog.lua:1187`) builds the id list locally from
  `self.on_device`, then calls `loadBooks`, which goes through `runConnected` and then asks the
  server for those books' metadata.
- The plugin already has an offline fallback: `fetchBookPage` falls back to
  `listSavedPage` (`bookorbit_catalog_lists.lua:148`) when the server doesn't answer. It never
  gets the chance offline, because `runConnected` stops first. The saved page is also keyed on the
  exact query, so the On device list (an id list) misses whenever the set of books changes.

## Fix options (all done from our plugin, BookOrbit stays unmodified)

1. **Don't prompt when offline:** wrap `runConnected` so that with Wi-Fi off it runs `fn`
   directly. Requests fail fast and the existing saved-page fallback shows cached lists. Cheap,
   and fixes most prompts. Risk: anything with no cache shows a retry error instead of a prompt.
2. **Local On device list:** override `loadOnDevice` to build the list from local data (the
   on-device map plus cached book metadata or the files' own metadata), with no server call.
   More work; makes On device always work offline.
3. **Background sync (phase 1):** keeps caches fresh so option 1 almost always has something
   to show.

Recommendation: 1 + 2, as part of phase 1. Option 1 first, check which taps still fail offline.

## To check
- Does `self.client` fail fast with Wi-Fi off, or wait for a timeout?
- What book metadata does BookOrbit cache locally (`.emu-home/cache/bookorbit/`)?

## Greyed download button after closing a book

Reproduced with the Enhancer switched off, so it is BookOrbit's: coming back to Home from a book, BookOrbit
builds the board's data while its on-device lookup is empty (marked filled, but holding nothing), so the
Continue reading play button became a greyed download button and On device said "0 books here" until
something else redrew. `Catalog.isOnDevice` is wrapped (`enhancer_bookorbit_hooks.lua`): when a book is
reported as not on the device and the lookup is empty, it is refilled from `StateManager.onDeviceMaps()`
(BookOrbit's own call, from its saved state) and asked again. Dev probe: devinput `ondevice`.
