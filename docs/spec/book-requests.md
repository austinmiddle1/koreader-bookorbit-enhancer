# Book requests on the Kobo

**Goal.** Use BookOrbit's request feature (ask for a book that isn't in the library; the server finds it through
its indexers and download clients and imports it) from the Kobo: see your requests and their progress, search
for a book and request it. Settings > Enhancer > Book requests.

**The blocker, and the way round it (option 2).** The request routes (`/api/v1/book-requests`) need the web
app's sign-in. The plugin's own credentials (KOReader sync user and key) only reach `/koreader/plugin/*`. So
the plugin signs in to the web API itself: `POST /auth/login` with `clientKind: "native"` and `deviceLabel:
"Kobo (Enhancer)"` returns an access token and a refresh token. **The password is typed once and never
stored**; the tokens are, per server, in the plugin's settings (so they are in `settings.reader.lua` and in
deploy backups, both git-ignored). The session shows in BookOrbit's web session list, where it can be revoked.
Option 1 (request routes added to the server's KOReader plugin API, one credential) stays the cleaner end state.

**Tokens.** The Kobo's clock is not trusted, so no expiry is computed: a call that answers 401 is retried once
after `POST /auth/refresh`. The server rotates the refresh token but accepts a replay of a recent one (a chain of
up to 5), so a response lost to a suspend is not fatal; the new tokens are saved the moment the call returns.
Refresh runs in its own short call, never inside the long search. One call at a time. A refresh that is refused
signs the account out (the password has to be typed again); the login is throttled to 5 a minute and is never
retried automatically. Neither password nor tokens are logged. Needs Wi-Fi: nothing here connects by itself.

**Parts** (`enhancer_requests_plan.lua` is pure and unit tested):
1. Sign in / sign out (sign out calls `/auth/logout`, then forgets the tokens). The username is prefilled with
   the sync user and editable (the web account can differ).
2. **My requests**: a list with status and, while downloading, progress; tap an open one to cancel it.
3. **Request a book**: one search box (title and author), `GET /metadata-fetch/stream` (server-sent events,
   ebook providers, a few results each), results annotated by `POST /book-requests/availability`: "In your
   library" (opens its page), "Requested - <status>", or tap to request (a confirmation first). Ebooks only for
   now.
4. Later: queue a fulfilled request's download automatically; requests typed offline and sent on the next sync.

**Payload.** The server refuses unknown fields, so a request is built field by field from the search result
(`provider` becomes `providerKey`; an integer `seriesIndex`; an http(s) `coverUrl`; `publishedYear` at most 9999;
no `metadataSources`; no empty arrays).

**Switch.** `feat_requests` (Settings > Enhancer > Features); off hides the section.
