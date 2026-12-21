# George Hall Library for Mac

A native macOS app (SwiftUI, macOS 14+) for browsing the George Hall Library, reading books offline and, for managers, sending books to people. It talks to `https://library.georgehalltuition.com/api/app/v1` as a public OAuth client. The app holds no server secret.

## Getting started

1. **Register the client once** (on a Mac with internet access):
   ```sh
   scripts/register-client.sh --write
   ```
   This reads the discovery document, registers "George Hall Library for Mac" with redirect URI `ghlibrary://oauth/callback`, and writes the returned `client_id` into `GeorgeHallLibrary/Config/AppConfig.swift`. **Send that `client_id` to George** so the server can be locked to this app. Don't run it again for each install.
2. Open `GeorgeHallLibrary.xcodeproj` in Xcode 16 or later.
3. In *Signing & Capabilities*, choose your team. App Sandbox and Hardened Runtime are already on. Signing with a team lets the app use the data-protection Keychain.
4. Build and run (⌘R).

Until a `client_id` is set, the sign-in screen says the app isn't set up yet.

## Layout

```
GeorgeHallLibrary/
  App/        App entry, menus (print/save/export removed), AppModel (state + sign-in/out)
  Auth/       Discovery, PKCE, ASWebAuthenticationSession sign-in, token refresh
  API/        API client, models (tolerant decoding), errors, ephemeral URLSession
  Security/   Keychain, encrypted state store, .ghl book cipher, on-disk paths
  Offline/    Keep offline / remove / renew / expire
  Reading/    Reading sessions and the encrypted reading-event queue
  Reader/     PDF (PDFKit, from memory) and EPUB (in-memory zip + WKURLSchemeHandler)
  Stores/     Catalogue, inbox, progress, network monitor, in-memory cover cache
  Views/      Home, library grid, book detail, inbox, offline books, send book, reader, settings
Support/      Info.plist (ghlibrary URL scheme), entitlements
scripts/      register-client.sh
```

## How the brief is met

| Brief | Where |
| --- | --- |
| OAuth 2.1 code + PKCE (S256), `state` check, `ASWebAuthenticationSession` with callback scheme `ghlibrary`, non-ephemeral | `Auth/OAuth.swift` |
| Tokens only in the Keychain (`AfterFirstUnlockThisDeviceOnly`, never synced); refresh before expiry and on 401; sign out if refresh is refused | `Security/Keychain.swift`, `TokenManager` |
| `403 account_disabled` → show the message, sign out, delete all offline books | `APIClient` fatal handler → `AppModel.signOut` |
| No Save As, Export, Share, Print, drag-out, Quick Look, Open in…, no document types | `LibraryCommands`, `SecurePDFView`, `SecureWebView`, no `CFBundleDocumentTypes` |
| Download `url` straight into memory, never stored or logged; ephemeral session with no cache | `BookDownloader`, `HTTP.session` |
| AES-GCM with `offline.key`, 1 MB chunks, a random nonce per chunk; ciphertext only, `<uuid>.ghl` | `Security/BookCipher.swift`, `OfflineLibrary.keep` |
| Folders excluded from backup and Spotlight | `AppPaths` (`isExcludedFromBackup`, `.noindex` folders) |
| Keys only in the Keychain; offline index, catalogue, progress and event queue encrypted | `Keychain.bookKeys`, `SecureStore` |
| PDF via `PDFDocument(data:)`; EPUB unzipped in memory and served by a `WKURLSchemeHandler`; copy and print disabled | `Reader/` |
| Licence: keep `keep_until`; renew online; delete past expiry, on sign-out, account change, 403 or 404 | `OfflineLibrary` |
| Reading records: a new session UUID for each opening; `open`, `page` on every turn, `hidden`/`visible`, `close`; ISO-8601 times with offset; sent at once or in batches of up to 200, oldest first; older than 30 days dropped | `ReaderSession`, `ReadingRecorder` |
| Send Book only when `can_send_books`; from a book, go straight to people; from the toolbar, pick a book first | `SendBookSheet` |
| Inbox with unread badge (sidebar and Dock); opening an item marks it read and opens the book; polled on activation and every 3 minutes | `InboxStore`, `InboxView` |
| Catalogue paged 200 at a time on launch and activation; kept per account and wiped on sign-out | `CatalogueStore` |
| `can_open_books_in_app` false → "Open on the Library Website" in place of Read and Keep Offline | `BookDetailView`, `BookOpener` |

Covers load into memory only, so one person's covers are never left on disk for the next.

## The `.ghl` format

```
"GHL1" | chunkSize u32 | plainLength u64 | chunkCount u32
repeat: sealedLength u32 | nonce(12) ‖ ciphertext ‖ tag(16)
```
Each chunk's AAD binds its index, the chunk count and the total length, so chunks can't be reordered, dropped or truncated.

## Checks still to do on a Mac

This code was written and partly tested on Linux. Every file passes `swiftc -parse`. The model decoding, the `.ghl` cipher (round trip and tamper, truncation and wrong-key rejection) and the in-memory EPUB/zip reader were compiled and run against test data. The AppKit, SwiftUI, PDFKit and WebKit layers have **not** been compiled yet. Expect to fix a few compiler errors the first time you build in Xcode, then check:

- Sign-in round trip, token refresh, and sign-out wiping `~/Library/Containers/com.georgehalltuition.library/Data/Library/Application Support/com.georgehalltuition.library/`.
- PDF and EPUB reading, single and two-page, arrow keys and trackpad swipes; copy, context menu and print stay disabled.
- Keep Offline, then read with Wi-Fi off; Remove from This Mac; licence expiry.
- Reading events queue while offline and send on reconnect.

## Notes

- Any assistant feature added later must be called **Copilot**, with no AI provider named.
- As the brief asks, the app shows no in-app notice about reading records. The school's own privacy notice should cover this tracking.
