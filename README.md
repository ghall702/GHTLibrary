<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="George Hall Library icon">

# George Hall Library

**The George Hall Tuition library, on your Mac.**<br>
Browse every book you can read, keep books for offline reading, and turn pages with a real page turn: by touch, on a smartboard, or with a trackpad.

<br>

<a href="https://github.com/ghall702/GHTLibrary/releases/latest/download/GeorgeHallLibrary.dmg">
  <img src="docs/download-button.svg" width="320" height="64" alt="Download George Hall Library for Mac">
</a>

<br><br>

[![Build](https://github.com/ghall702/GHTLibrary/actions/workflows/build-mac.yml/badge.svg)](https://github.com/ghall702/GHTLibrary/actions/workflows/build-mac.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-122952?logo=apple&logoColor=white)
![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-universal-cca345)

</div>

---

## Install

1. **[Download GeorgeHallLibrary.dmg](https://github.com/ghall702/GHTLibrary/releases/latest/download/GeorgeHallLibrary.dmg)** and open it.
2. **Drag George Hall Library into Applications.**
3. **Open it.** The first time, macOS may say it can't check the app. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

Then sign in with your George Hall Tuition Microsoft 365 account.

> Every version is on the [Releases page](https://github.com/ghall702/GHTLibrary/releases). Needs macOS 14 Sonoma or later.

## What it does

| | |
| --- | --- |
| 📚 **Your library** | Every book you're allowed to read, by shelf, with search by title, author, series or ISBN. |
| 📖 **Real page turns** | Pages turn in 3D and follow your finger as you drag. Two-page spreads turn over the spine like a book. Prefer a slide or no animation? Change it in the reader or in Settings. |
| ✋ **Touch and smartboards** | Drag the page, tap its left or right edge, or use the large on-screen arrows. Works with touchscreen Macs, smartboards, trackpads, mouse wheels, arrow keys and presentation clickers. Full screen with one click. |
| ✈️ **Read offline** | Choose **Keep Offline** to read without internet for 30 days. Books on your Mac are encrypted and open only in this app. |
| 📨 **Sent to you** | Books your teachers send you arrive in your inbox, with an unread badge on the Dock icon. |
| 🧑‍🏫 **Send books** | Staff can send a book to students or colleagues with a note. |

## Using it on a smartboard

- Click **Full Screen** in the reader's toolbar (or press ⌃⌘F).
- **Drag** across the page to turn it. The page follows your finger, so you can stop halfway and let go to put it back.
- **Tap** near the left or right edge to go back or forward. The big arrows appear whenever you touch the board and fade away after a few seconds.
- Clickers and pens that send **Page Up / Page Down**, the **arrow keys** or **Space** turn pages too.
- Choose **Two Pages** for a book-style spread on a wide board.

---

<details>
<summary><b>For developers</b></summary>

### Getting started

1. **Register the client once** (on a Mac with internet access):
   ```sh
   scripts/register-client.sh --write
   ```
   This reads the discovery document, registers "George Hall Library for Mac" with redirect URI `ghlibrary://oauth/callback`, and writes the returned `client_id` into `GeorgeHallLibrary/Config/AppConfig.swift`. **Send that `client_id` to George** so the server can be locked to this app. Don't run it again for each install.
2. Open `GeorgeHallLibrary.xcodeproj` in Xcode 16 or later.
3. In *Signing & Capabilities*, choose your team. App Sandbox and Hardened Runtime are already on. Signing with a team lets the app use the data-protection Keychain.
4. Build and run (⌘R).

Until a `client_id` is set, the sign-in screen says the app isn't set up yet.

### Layout

```
GeorgeHallLibrary/
  App/        App entry, menus (print/save/export removed), AppModel (state + sign-in/out)
  Auth/       Discovery, PKCE, ASWebAuthenticationSession sign-in, token refresh
  API/        API client, models (tolerant decoding), errors, ephemeral URLSession
  Security/   Keychain, encrypted state store, .ghl book cipher, on-disk paths
  Offline/    Keep offline / remove / renew / expire
  Reading/    Reading sessions and the encrypted reading-event queue
  Reader/     PDF (PDFKit, from memory), EPUB (in-memory zip + WKURLSchemeHandler),
              PageTurnView (3D page turn / slide, finger-tracking, touch and trackpad)
  Stores/     Catalogue, inbox, progress, network monitor, in-memory cover cache
  Views/      Home, library grid, book detail, inbox, offline books, send book, reader, settings
Support/      Info.plist (ghlibrary URL scheme), entitlements
scripts/      register-client.sh
```

### How the brief is met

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

### The `.ghl` format

```
"GHL1" | chunkSize u32 | plainLength u64 | chunkCount u32
repeat: sealedLength u32 | nonce(12) ‖ ciphertext ‖ tag(16)
```
Each chunk's AAD binds its index, the chunk count and the total length, so chunks can't be reordered, dropped or truncated.

### Checks still to do on a Mac

The app builds on every push (GitHub Actions, Xcode 16, macOS 15). The model decoding, the `.ghl` cipher and the in-memory EPUB reader were also tested against sample data. Things to try by hand on a real Mac:

- Sign-in round trip, token refresh, and sign-out wiping `~/Library/Containers/com.georgehalltuition.library/Data/Library/Application Support/com.georgehalltuition.library/`.
- PDF and EPUB reading, single and two-page; page turns by drag, edge tap, trackpad swipe, mouse wheel, arrow keys and a clicker; touch on a smartboard or touchscreen Mac; copy, context menu and print stay disabled.
- Keep Offline, then read with Wi-Fi off; Remove from This Mac; licence expiry.
- Reading events queue while offline and send on reconnect.

### Notes

- Any assistant feature added later must be called **Copilot**, with no AI provider named.
- As the brief asks, the app shows no in-app notice about reading records. The school's own privacy notice should cover this tracking.

</details>
