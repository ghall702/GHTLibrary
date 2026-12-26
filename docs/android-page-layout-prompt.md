# Prompt for the Android app (Claude Code): recommended page layout for every book

Paste everything below the line into the Claude Code session that works on
`ghall702/GHTLibraryAndroid`.

---

## What this is

The George Hall Library website uses Copilot to decide how each book reads best:

- one page at a time,
- two pages side by side, paired from the first page, or
- two pages side by side with the cover on its own, so the pairs start at page 2.

The library server now gives the apps that same answer through the app API
(`https://library.georgehalltuition.com/api/app/v1`). The Mac app already uses it. Please build
the same into the Android app so a book opens in its best layout, while the reader's own
layout choice still wins.

The server side is done but **may not be live yet**: it goes live when George publishes the
site. Until then the new field is missing and the new call returns 404. The app must behave
exactly as it does today in that case, with no error, message or delay.

## The server side (what Lovable built)

### 1. `page_layout` on every book

`GET /books` and `GET /books/{idOrSlug}` now include a `page_layout` field on every book object.
It is exactly one of:

| `page_layout` | Meaning | Website's own name |
| --- | --- | --- |
| `"single"` | One page at a time | "single" |
| `"spread_from_1"` | Two pages, paired from the first page (1–2, 3–4, …) | "paired from the first page" |
| `"spread_from_2"` | Two pages, cover on its own (1, then 2–3, 4–5, …) | "cover on its own" |
| `null` | Not worked out yet | — |

### 2. New call: `POST /books/{idOrSlug}/layout`

- Request body: `{}`. Same bearer token as every other call.
- Response, always status 200 when allowed: `{"page_layout": "single" | "spread_from_1" | "spread_from_2" | null}`.
- If the layout is already known, it answers at once.
- If not, the server works it out with the website's own Copilot layout logic, **saves it for
  everyone** (all users and both apps), and returns it.
- If it can't decide, it returns `{"page_layout": null}` with status 200.
- Sign-in, the client lock and visibility follow the same rules as `GET /books/{idOrSlug}`:
  401 for a missing, expired or unapproved token (`invalid_client`), 403 for a disabled or
  not-allowed account, 404 if the book isn't found or not visible. Handle them exactly as you
  handle those codes for `GET /books/{idOrSlug}`, including the one token refresh on 401 that
  `LibraryApi.exchange` already does.
- The response never contains the file link or anything secret.
- Both changes are described in `openapi.json`.

### 3. Details the server team pointed out

- **A default saved on the website wins.** If staff save a default layout for a book on the
  website, `page_layout` returns that instead of Copilot's answer. The existing
  `default_spread_mode` field you already read is that same saved default. Treat `page_layout`
  as the main source and `default_spread_mode` only as a fallback for when `page_layout` is
  `null` or missing.
- **EPUBs always report `spread_from_1`**, because that is how the website opens them. Never
  apply "cover on its own" to an EPUB.
- **Some PDFs may stay `null`.** Locked PDFs, or PDFs whose pages are very scattered inside the
  file, may come back `null`, because the server reads only small pieces of each file rather
  than whole books. `null` is normal: fall back as described below.
- Answers are quick. On 30 real library books, up to 147 MB, every one answered in under a
  second.
- Only one book has a saved layout so far. The other 1,061 fill in as the apps open them, so
  for now most books start as `null` in `GET /books` and are only worked out by `POST …/layout`.
  That is why the app must make the POST call, not just read the field.

## What to build in the Android app

Code locations below are from the current `main`. Check them before editing, as they may have
moved.

### A. Model (`core/…/core/Models.kt`, `core/…/core/Spreads.kt`)

1. Add to `Book`: `@SerialName("page_layout") val pageLayout: String? = null`.
   - Keep it a `String?` so any unexpected value still decodes, like the other lenient fields.
   - Books are cached as JSON in the Room `books` table (`BookRow.json`), so this field is
     cached automatically and needs no database migration. Check that the cache serialises
     with the same `LibraryJson`, so the field survives a round trip.
2. Add a new type. Don't reuse the name `PageLayout`: that is already the reader setting
   `AUTO`/`SINGLE`/`DOUBLE`. For example, in `Spreads.kt`:

   ```kotlin
   /** The layout the library recommends for a book. */
   enum class RecommendedLayout {
       SINGLE, SPREAD_FROM_1, SPREAD_FROM_2;

       companion object {
           /** Null for null, blank or anything unexpected. */
           fun parse(value: String?): RecommendedLayout? = when (value?.trim()?.lowercase()?.replace('-', '_')) {
               "single" -> SINGLE
               "spread_from_1" -> SPREAD_FROM_1
               "spread_from_2" -> SPREAD_FROM_2
               else -> null
           }
       }
   }
   ```

   Also add `val Book.recommendedLayout get() = RecommendedLayout.parse(pageLayout)`.

### B. API (`core/…/core/LibraryApi.kt`)

Add, next to `file()` and `cover()`:

```kotlin
/** The best page layout for a book; the server works it out the first time it's asked. */
suspend fun layout(idOrSlug: String): RecommendedLayout? =
    RecommendedLayout.parse((post("books/", idOrSlug, "layout") as? JsonObject)
        ?.get("page_layout")?.jsonPrimitive?.contentOrNull)
```

- It uses the existing `post` → `send` → `exchange` path, so auth, the one refresh, the
  `invalid_client` handling and errors all stay the same.
- The caller (section C) must treat **any** failure as "no recommendation": 404 from a server
  that isn't published yet, a network error, a timeout or an odd response. It must never show
  an error for this call.
- **Exception:** `403 account_disabled` must still go through the existing handling (show the
  message, sign out, delete all offline books), exactly as for any other call. Check how other
  calls route that and don't swallow it.
- Never log the request or response.

### C. When to ask (`app/…/reader/ReaderActivity.kt`, `load()`)

1. When a book is opened, start working out the recommendation **at the same time as** the file
   download or the offline decrypt, not after it:
   - If the cached or fetched `Book` already has a `recommendedLayout`, use it and make no call.
   - Otherwise, if online, call `api.layout(id)` with a **6-second** time limit
     (`withTimeoutOrNull`).
   - If offline, use whatever the cached `Book` has, possibly `null`.
2. Open the book once the file is ready and the layout answer has arrived or given up, whichever
   is later. The file almost always takes longer, so this adds no delay in practice.
3. If the answer is not null, save it into the cached book JSON for this person (through
   `UserLibrary`, wherever `BookRow` is written), so it's known next time, including offline.
   Never write one person's books into another person's cache. The existing per-person cache
   rules still apply.
4. Keep the answer in the reader's state (`ReaderModel` or equivalent) as
   `recommended: RecommendedLayout?`.

### D. How it decides the layout (`ReaderScreen.kt` and `Spreads.useDouble`)

The reader's existing setting stays: **Automatic layout / Single page / Two pages**
(`PageLayout.AUTO/SINGLE/DOUBLE`, saved in `ReaderLook`). The new rules:

| Reader setting | `recommended` | Two pages? | Cover on its own? |
| --- | --- | --- | --- |
| Automatic | `SINGLE` | No | — |
| Automatic | `SPREAD_FROM_1` | Only if the screen is roomy (wider than 700 dp) **and** wider than tall | No |
| Automatic | `SPREAD_FROM_2` | Only if roomy and wider than tall | Yes (PDF only) |
| Automatic | `null` | Today's rule: roomy, wider than tall, and `SpreadPreference.parse(defaultSpreadMode).allowDouble` | Today's rule: `SpreadPreference…coverAlone` |
| Single page | any | No | — |
| Two pages | `SPREAD_FROM_2` | Yes, if roomy (as today) | Yes (PDF only) |
| Two pages | `SPREAD_FROM_1` or `SINGLE` | Yes, if roomy | No |
| Two pages | `null` | Yes, if roomy | Today's rule: `SpreadPreference…coverAlone` |

- The reader's explicit Single page or Two pages choice always wins over the recommendation.
- Automatic is the default and is what follows the library's answer.
- The "roomy and wider than tall" checks still apply, so a phone held upright always shows one
  page.
- For EPUB, never pass "cover on its own" (`coverAlone = false`), whatever comes back.
  "Two pages" for EPUB follows the same Automatic/Single/Two rules.
- Put this decision in **one pure function in `core`** (e.g. replace or extend
  `Spreads.useDouble` with something like
  `Spreads.decide(setting, roomy, wide, recommended, preference, isEpub): Pair<Boolean, Boolean>`
  returning `double` and `coverAlone`). Use it in both places that currently compute them:
  - the `double` / `preference.coverAlone` lines in `ReaderScreen` (around
    `val preference = SpreadPreference.parse(book?.defaultSpreadMode)`),
  - and the `model.pagesShown = BookSpreads(…)` call.
- `BookSpreads.of(page)` already keeps the reader on the same page when the layout changes;
  keep it that way.
- Don't change the layout while the book is open just because an answer arrived late (after the
  6-second limit). Save it for next time instead. Switching under the reader's finger is jarring.

### E. What not to change

- **No new on-screen text** about this: no "Copilot chose this layout" label, toast or notice.
  The layout simply is what it is. Any assistant feature is only ever called **Copilot**; never
  name an AI provider anywhere in the app, its strings or its logs.
- **No change to the book file rules:**
  - Fetch the five-minute file `url` straight into memory, and never store or log it.
  - Keep encryption, the offline vault and the "no loose files, ever" rules exactly as they are.
- **No new permissions and no new hosts.** The call goes to the same API base.
- **No notice that reading is recorded.**
- Don't remove `default_spread_mode` support. It is the fallback.
- Keep the page-turn animation, sound and Copilot exactly as they are.

## Tests to add (`core/src/test/…`)

1. `RecommendedLayout.parse`:
   - `"single"`, `"spread_from_1"`, `"spread_from_2"`;
   - case and hyphen variants (`"SPREAD-FROM-2"`);
   - `null`, `""` and `"something_else"` → `null`.
2. `Book` decoding:
   - with `page_layout` present, `null`, missing, and an unknown string;
   - a round trip through `LibraryJson` keeps the field.
3. The decision function: every row of the table in section D, plus:
   - EPUB never returns "cover on its own";
   - narrow or upright screens never return two pages in Automatic.
4. `LibraryApi.layout()` with the existing test server setup (see `LibraryApiTest`):
   - 200 with each value, and 200 with `null` → the right result;
   - the request is `POST …/books/<id>/layout` with body `{}` and the bearer token;
   - 404 → throws (the caller turns that into "no recommendation");
   - 401 → refreshes once and retries, as other calls do;
   - `invalid_client` → no refresh, as other calls do.

Run the whole existing test suite and keep it green. The page-turn, licence, cipher and Copilot
tests must not change.

## Done when

- A book with `page_layout: "spread_from_2"` opens on a landscape tablet as cover alone, then
  pairs 2–3, 4–5.
- A book with `"spread_from_1"` opens as pairs 1–2, 3–4.
- A book with `"single"` opens one page at a time in Automatic.
- In every case, choosing Single page or Two pages in the reader overrides it.
- A book whose `page_layout` is `null` makes one `POST …/layout` call when opened online. The
  answer is used, and it's cached so the next opening, even offline, needs no call.
- With the server not yet published (404), books open exactly as before: same layout, no
  error, no extra wait.
- Phones held upright always show one page.
- EPUBs never show "cover on its own".
- All tests pass, the build is green, and a release is made the way this repo normally makes one.

## For reference: what the Mac app does

The Mac app (`ghall702/GHTLibrary`, v1.0.19 and later) reads `page_layout`. When it's missing or
`null`, it calls `POST /books/{idOrSlug}/layout` alongside the download, with a 6-second limit.
It ignores any failure. It maps `single` → one page, `spread_from_1` → two pages, and
`spread_from_2` → two pages with the cover alone.

On the Mac, the order is:
1. A layout the reader picked for that book.
2. The library's recommendation.
3. The layout last used.

Android keeps its own Automatic / Single / Two pages setting instead, with Automatic following
the recommendation, as set out above.
