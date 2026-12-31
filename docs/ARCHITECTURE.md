# Architecture

Cukup is a two-part system: an offline-first Flutter app and a small serverless API. Everything runs on free tiers.

## Components

```mermaid
flowchart TB
    subgraph App["Flutter app"]
        direction TB
        F["features/ (screens)"]
        P["data/providers.dart (Riverpod)"]
        C["core/ (pure Dart logic)"]
        D["data/ (Drift DB, API, OCR, sync)"]
        F --> P --> D
        P --> C
    end
    subgraph Worker["Cloudflare Worker (Hono)"]
        R["routes/"]
        A["auth + TOTP"]
        RC["receipt.ts (reconcile)"]
        R --> A
        R --> RC
    end
    D1[("D1: entries")]
    D2[("D1: receipt photos")]
    D <--> R
    R --> D1
    R --> D2
```

| Layer | Responsibility |
|---|---|
| `core/` | Pure Dart: money formatting, bill splitting, friends ledger, weekly carry-over, duplicate detection, recurring schedule, screenshot parser, CSV, update parsing. No Flutter imports, so it is fast to unit test. |
| `data/` | Drift database, API client, sync, ML Kit OCR, offline receipt parser, notifications, widget sync, OTA updater. |
| `features/` | One file per screen or reusable widget. |
| Worker | Auth, CRUD and sync endpoints, receipt parsing, CSV export, ledger storage. |

## Data model

```mermaid
erDiagram
    categories ||--o{ transactions : classifies
    transactions ||--o{ transaction_items : contains
    transactions ||--o| receipt_images : "photo of (second database)"
    categories ||--o{ recurring : classifies
    goals ||--o{ sweeps : receives

    transactions {
        text id PK "client UUID"
        text spent_at "YYYY-MM-DD"
        int amount_cents "my share"
        int receipt_total_cents "full bill"
        int tax_cents
        text payment_type
        int counts_toward_cap
        real lat "where you paid"
        real lng
        text place "readable name"
        text deleted_at "soft delete"
    }
    receipt_images {
        text txn_id PK
        blob data "JPEG under 1 MB"
    }
    transaction_items {
        text id PK
        text name
        int price_cents
        int included
    }
```

Design choices:

- **Integer cents everywhere.** `RM 12.50` is `1250`. No floating point touches money.
- **Client-generated UUIDs** mean a retried sync can never create duplicates.
- **Soft deletes** (`deleted_at`) let deletions propagate to other devices.
- **ISO 8601 UTC timestamps** compare correctly as strings, which keeps "newer wins" logic simple.
- **Dates are plain `YYYY-MM-DD` in Malaysia time (UTC+8)**, so a late-night entry lands on the day the user means.

## Sync

The phone writes first and syncs when it can: push local changes, then pull anything newer (`updated_since`). Entries merge by `updated_at`. The friends ledger is a single JSON document stored in its own table. A local dirty flag decides whether to push. The phone and the website can both change it, so each keeps the copy it last agreed on with the server: when the server has another one by now, the changes made here are put on top of it (`mergeLedgers`). A push names the copy it was made from (`on_top_of`), and the server turns it away when that is no longer its own. The fetch is one request (`/sync`); a server without it is asked route by route.

Changes wait in a queue on the phone. A temporary failure (no connection, 5xx, 403, 408, 429) is tried again later. A change the server refuses for good is kept, marked with the reason, listed under "needs attention" and tried once more at each app start; it never blocks the changes behind it. Once per install, and whenever Fix is tapped in Check my data, the phone compares entry ids with the server and sends whatever the server is missing.

When a sign-in runs out, only syncing stops: the app stays usable and offers "Sign in to sync".

## Website

The same Flutter app, built for the web and served by the Worker as static files (`[assets]` in `wrangler.toml`), so it shares the API's address and needs no cross-origin access. Paths that are not one of its files go to the API.

- **Database.** Drift runs on SQLite compiled to WebAssembly. `web/sqlite3.wasm` and `web/drift_worker.js` come from the drift package in `pubspec.lock` and are replaced together with it. The browser keeps the data in IndexedDB. `web/_headers` leaves out `Cross-Origin-Embedder-Policy`: with it drift picks a storage that made a sync take 7 seconds instead of 1.
- **Phone only.** Detection, OCR, reminders, widget, updater and app lock are skipped with `kIsWeb`. Photos are shown straight from the server.
- **Layout.** One 560 px column in the middle of a wide window.
- **Sign-out** syncs, then empties the browser's copy. It refuses while changes are still waiting.

## Receipt pipeline

```mermaid
flowchart LR
    A["Photo"] --> B["ML Kit OCR<br/>on device"]
    B --> C{"Server<br/>reachable?"}
    C -- yes --> D["Worker: Gemini<br/>JSON schema output"]
    D --> E["reconcile()"]
    C -- no --> F["Offline rule parser<br/>EN / MS / ZH"]
    E --> G["Review screen"]
    F --> G
```

1. The image is turned into text on the phone. A copy shrunk to about 900 px is kept for the entry; the full-size photo is deleted.
2. The text goes to the Worker, which asks Gemini for structured output against a JSON schema (items with quantity and unit price, service charge, SST, total).
3. `reconcile()` in `worker/src/receipt.ts` enforces the arithmetic: quantity x unit price must match the line total, and tax and service are copied only when printed.
4. If the server is unreachable or fails, the on-device parser takes over with a deliberately cautious confidence score, so uncertain fields are highlighted for the user to check.

Payment screenshots are noticed by `ScreenshotWatch.kt`, which lives inside the notification listener, so nothing extra runs in the background. It looks at the newest image in the Screenshots folder, reads it with ML Kit on the phone, and lets `ScreenshotRules.kt` (plain Kotlin, unit tested) decide whether it is worth a banner. Cukup does not use an accessibility service to take screenshots itself: Malaysian bank apps restrict themselves when an app from outside the Play Store has one.

Receipt photos sync through the same pending queue as entries, under the key `img:<id>`. A photo waits until its entry is on the server (the upload is retried if the server answers 404), and another phone downloads it lazily the first time the entry's details are opened. On the server photos have a database of their own, so they can never fill up the one with the entries. An hourly job moves photos from the older layout and clears those of entries deleted over 30 days ago.

Malaysia has two common charges, a 6% SST and a 10% service charge, and shops differ in which they apply. The pipeline reads what is printed and never calculates tax itself. The review screen warns if items plus charges do not match the receipt total.

## Payment detection

```mermaid
flowchart LR
    N["Notification from a<br/>wallet or bank app"] --> L["PaymentListener<br/>(Android service)"]
    L --> D{"PaymentDetect:<br/>money going out?"}
    D -- no --> S["Logged as skipped<br/>(numbers masked)"]
    D -- yes --> F[("detected.jsonl<br/>app-private file")]
    F --> P["Heads-up banner:<br/>Save / Delete"]
    P --> F
    F --> A["Flutter: Home card,<br/>saves entries"]
```

The listener is a native `NotificationListenerService`, so it works while the Flutter app is closed. It only looks at an allowlist of apps, matched by package name or app label. `PaymentDetect.kt` holds every rule as pure Kotlin with no Android classes: is the text money going out, how much, which shop, which card. It is the only copy of those rules and is covered by JUnit tests that run on the computer (`gradlew :app:testDebugUnitTest`), including real notification wording such as a Google Wallet tap.

The service and the app communicate through files in the app's private storage, each with exactly one writer, so no locking is needed. The service appends to `detected.jsonl`: detections, merges (a bank and a wallet reporting the same amount within 5 minutes) and the Save / Delete taps. Flutter only reads it and keeps its own list of handled ids. In the other direction Flutter writes `detect_ctx.json` (category names, learned shop rules, remembered card types) so the banner can show a category and payment type while the app is closed. When the app next opens or resumes it turns every "Save" into an entry with a fixed id (`det-<id>`), which makes saving idempotent. Nothing is ever saved without an explicit Save.

Tapping the banner starts the app with the detection id, which opens a Confirm sheet (a transparent route over whatever screen was showing) for editing before saving.

**Saving while the app is closed.** The banner's Save button records the tap, then starts a headless Flutter engine through the home-screen widget package's background receiver and WorkManager. The Dart entry point (`lib/data/background.dart`) builds a Riverpod container and runs the same controller the app uses: create the entry, update the widget, refresh reminders, and wait for a sync. It opens its own database connection, so when the app returns to the foreground it marks the entry tables as changed to refresh its lists. Because entries have fixed ids, the background run and the open app can both try to save and still produce one entry.

## Location

"Save where I paid" stores a local switch, also copied into `detect_ctx.json` so the Android listener can read it while the app is closed. Forms start a position request when they open (`SpotGrab`: last known fix under two minutes old, else a fresh one with a 10 second limit) and take whatever has arrived on Save. Save never waits; a position that arrives later is added to the saved entry. For detected payments, `PaymentLocation.kt` reads Android's `LocationManager` after the `pay` line is written and appends a `{"k":"loc"}` line to the inbox. Flutter attaches it to the pending detection, or to the saved entry if Save was tapped first. Place names come from the platform geocoder; entries that have a position but no name are retried during sync, a few at a time.

## App state sync

Small settings-like records (savings goal and sweeps, shop-to-category rules, remembered cards, reminder switches, pay link, bill names, instalment plans, statement dates) are local key-value rows. They sync as one document, `{ "v": 1, "kv": {...} }`. The phone remembers the document as it stood after the last sync, which lets a pure function (`core/app_state.dart`, unit tested) decide the merge: if nothing changed locally, take the server copy; if something did, keep both, and what was changed here wins over the server's. These values are only ever added or changed, never removed, so the union loses nothing. Only an allowlist of keys travels, in both directions, so a bad document cannot touch unrelated settings.

## Categories

Categories are owned by the server and replaced wholesale on each pull, so the phone never has to merge them. Each carries `cap_default`, which sets the starting position of the "counts toward weekly cap" switch for new entries. Deleting a category reassigns its entries, repeating items and shop rules to a fixed fallback ("Other" or "Other income") in one batch and bumps `updated_at`, so the change reaches every device through the normal sync.

Accounts (the `payment_methods` table) follow the same pattern: a server-owned list replaced on each pull. An entry stores both the account's **type** (`payment_type`, which the rules use) and its **name** (`payment_method`); older entries without a name read correctly from their type. Totals per account go by that name (`core/accounts.dart`, unit tested), so a rename is carried over to the entries: on the server in one batch, and on the phone right after. An edit still waiting on the phone is stamped just after the server's rename, or newer-wins would drop it. Entries whose account is gone are grouped as "Deleted accounts". `wallet_name` holds what Google Wallet calls a card, so a detected payment finds its account whatever you named it. The phone's database went from schema 4 to 5 for this (one new table, two new nullable columns); the upgrade is covered by a unit test that builds an old-version database and opens it with the new code.

## Split maths

A bill becomes a list of slots, one per unit ordered. Each slot records who had it; several people on one slot share it evenly, and a slot can be marked as a treat.

1. Each person's subtotal is the sum of their slots.
2. Tax, service charge and rounding are spread in proportion to those subtotals using **largest-remainder allocation**, so the shares add up to the receipt total to the sen.
3. Slots nobody is tracking take their share of tax but are charged to nobody.
4. A treat puts the slot on the payer, so it counts toward their weekly spending.
5. Odd sen go to the payer.

Only the payer's own share is saved as the transaction amount and counts toward the weekly cap. Each friend's share becomes a debt linked to the transaction id, so editing the receipt replaces its debts and deleting it removes them.

## Bills, statements and instalments

Everything on the Bills screen is worked out by `core/bills.dart` (pure Dart, unit tested) from entries and the `bills` table each time. Nothing has to run on the 10th or on a statement day, and the server needed no change.

| Row id | What it is |
|---|---|
| `bt-<type>-<YYYY-MM>` | One of your bills, for the round that starts on the 10th of that month. No row yet means RM 0. |
| `inst-<plan>-<n>` | One instalment. The plan is the id of the purchase, or a new one. |
| `st-<account>-<YYYY-MM>` | A statement, by the month it closes in. Stored only once its total is changed or it is paid. |
| `bill-<row id>` | The entry made by paying (in `transactions`). |

- **Settings** are key-value rows in the app state document: `billtype.<id>`, `plan.<id>` (its account) and `stmt.<account>` (statement day, due day, first statement).
- **An instalment has no paid mark of its own.** It is paid when its statement is, so undoing a payment cannot leave the two out of step.
- **The entry for a statement** holds the full payment in `receipt_total_cents` and only the new spending in `amount_cents`. Its source is `recurring`, the closest the server accepts; the id tells it apart.
- **A purchase with an instalment row is left out of totals** (`spendingProvider`), so it never counts next to its own payments.

## Weekly cap and carry-over

Overspending in a week becomes debt that later weeks repay, taking at most a fixed share of the base cap each week. Underspending is never added to a later week; leftover money could go to the savings sweep, which is hidden since 2.6.0. The available cap is derived from entries on demand, so edits to past entries correct everything after them.

## Notifications and widget

Reminders (bills, daily nudge, weekly summary, cap alerts) are scheduled locally, so they work offline and cost nothing. The home-screen widget is updated whenever the cap or this week's spend changes.

## Over-the-air updates

`scripts/release.ps1` bumps the build number, builds a signed arm64 release APK, and publishes it with a small `version.json` to a **private** GitHub repo. The app asks the Worker (`GET /update/latest`, signed in) once a day; the Worker reads the newest release with a read-only token (`GITHUB_TOKEN` secret, repo in `RELEASES_REPO`) and returns its `version.json` with the APK link pointing back at itself (`GET /update/apk`, streamed). The app compares build numbers and hands the downloaded APK to the Android installer through a `FileProvider`. Nobody without the app password can download a build, and the app only sends its sign-in to its own server.
