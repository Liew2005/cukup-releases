<div align="center">

# Cukup

**A free, private spending companion for Malaysia.**
Scan a receipt, catch every e-wallet and card payment, split the bill with friends, and stay under a weekly cap. No subscription, no bank login.

![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?logo=dart&logoColor=white)
![Cloudflare Workers](https://img.shields.io/badge/Cloudflare-Workers%20%2B%20D1-F38020?logo=cloudflare&logoColor=white)
![TypeScript](https://img.shields.io/badge/TypeScript-Hono-3178C6?logo=typescript&logoColor=white)
![Platform](https://img.shields.io/badge/Android%20%2B%20Web-3DDC84?logo=android&logoColor=white)
![Cost](https://img.shields.io/badge/running%20cost-RM%200-2ea44f)
![Version](https://img.shields.io/badge/version-2.7.0-1f6f4a)
![Tests](https://img.shields.io/badge/tests-260%20Flutter%20%2B%20Kotlin%20%2B%20worker%20suites-brightgreen)

[Download](#download) · [What's new](#whats-new) · [Screenshots](#screenshots) · [Features](#features) · [Architecture](#architecture) · [Engineering highlights](#engineering-highlights) · [Getting started](#getting-started) · [Docs](#documentation)

</div>

<p align="center"><img src="docs/screenshots/hero.png" alt="Cukup 2.0: Home with the weekly cap, a detected payment banner, a bill split by item, and entry details with the receipt photo" width="100%"></p>

---

## Download

Current version: **2.7.0** ([what changed](docs/CHANGELOG.md)), for Android (sideloaded) and the browser. Builds and the live site are **not public**: the app is in private use, and updates are delivered only to signed-in phones through its own server.

To run Cukup yourself, deploy your own Worker and build the app from this source (see [Getting started](#getting-started)).

## Why Cukup?

*Cukup* means "enough" in Malay. Most expense trackers want a subscription, a bank login, or both. Cukup is built around one question: **"Am I still within what I decided is enough this week?"**

It is a personal project I designed, built, and use every day. It covers the full path from idea to product: requirements and planning, a Flutter client for Android and the web, a serverless backend, an OCR and AI receipt pipeline, over-the-air updates, and a test suite. It runs on free tiers, so the running cost is RM 0.

## What's new

**2.7: Cukup in the browser.** The same Flutter app, compiled for the web and served by the same Worker. Two devices can now change the data at once: each keeps the copy it last agreed on with the server, and a three-way merge puts both sets of changes together.

**2.6: bills, statements and instalments.** Each card and pay-later account has a statement day and a due day, and its bill adds up from your purchases. Instalments land on the right statements, and nothing is counted twice: paying a statement adds only what was not counted when you bought it.

<table>
<tr><td align="center" width="68%"><img src="docs/screenshots/09-website.png" alt="Cukup in a laptop browser: left this week, accounts and the week's bars" width="560"><br><sub>In the browser</sub></td><td align="center" width="32%"><img src="docs/screenshots/10-bills.png" alt="Bills: card and pay-later statements that add up by themselves, and monthly bills" width="220"><br><sub>Statements, instalments and monthly bills</sub></td></tr>
</table>

<p align="center"><sub>Real screens, sample data.</sub></p>

**Since 2.0**

- **Catches payments for you.** TNG, ShopeePay, Grab, Google Wallet taps and 7 Malaysian banks: a banner drops down with the amount, shop and category. Nothing is saved until you tap Save.
- **Accounts as cards.** "AmBank Visa", "TNG", "Cash": slide through them to see what you spent with each. Only the last 4 digits of a card are ever kept.
- **Where you paid.** Optional: each entry notes where you were, with Open in Maps.
- **Receipt photos kept.** Zoom into the original receipt from the entry.
- **Log it from a screenshot.** For online orders that send no notification: screenshot the order page, check what was filled in, save.
- **Check my data.** See that everything on the phone is on your server, and spot anything logged twice.
- **Re-split any bill.** Tap a bill on a friend's page and change who had what.

Full history in the [changelog](docs/CHANGELOG.md).

## Screenshots

<table>
<tr><td align="center" width="25%"><img src="docs/screenshots/01-home.png" alt="Left this week, at a glance" width="200"><br><sub>Left this week, at a glance</sub></td><td align="center" width="25%"><img src="docs/screenshots/02-payment-banner.png" alt="Paid with TNG? Save it in one tap" width="200"><br><sub>Paid with TNG? Save it in one tap</sub></td><td align="center" width="25%"><img src="docs/screenshots/03-confirm.png" alt="Check before it counts" width="200"><br><sub>Check before it counts</sub></td><td align="center" width="25%"><img src="docs/screenshots/04-quick-add.png" alt="Logged in seconds" width="200"><br><sub>Logged in seconds</sub></td></tr>
<tr><td align="center" width="25%"><img src="docs/screenshots/05-split.png" alt="Split by item, to the sen" width="200"><br><sub>Split by item, to the sen</sub></td><td align="center" width="25%"><img src="docs/screenshots/06-friend.png" alt="Who owes you, and for what" width="200"><br><sub>Who owes you, and for what</sub></td><td align="center" width="25%"><img src="docs/screenshots/07-details.png" alt="Where you paid, and the receipt" width="200"><br><sub>Where you paid, and the receipt</sub></td><td align="center" width="25%"><img src="docs/screenshots/08-month-review.png" alt="Your month, summed up" width="200"><br><sub>Your month, summed up</sub></td></tr>
</table>

<p align="center"><sub>Screens from the Cukup 2.0 design (sample data). Names, shops and amounts are made up.</sub></p>

## Features

### Capture

| Feature | What it does |
|---|---|
| **Payment detection** | Reads payment notifications from TNG, ShopeePay, Grab, Google Wallet and AmBank, UOB, HSBC, CIMB, GXBank, Ryt Bank, HLB. A banner offers Save or Delete; nothing is logged until you tap Save. Optionally, a full-screen card opens right after you pay (Save, Split bill, Delete, Later), with a 9 pm check for anything left. |
| **Split a payment from its receipt** | Split bill on a detected payment opens the camera; tick who had what and your share is saved as that payment, with each friend's part on their page. |
| **Receipt scanning** | Text is read on the phone (ML Kit), then structured by Gemini through the backend, with an offline parser as backup. Quantity-aware review, and the photo is kept with the entry. |
| **Quick add** | Where, description, category and account, with the keypad and Save always on screen. |
| **Screenshot import** | Share a TNG or bank payment screenshot to Cukup; amount, payee, reference and date are filled in. |
| **Where you paid** | Optional. Each entry notes where you were, including detected payments, with Open in Maps. |

### Plan

| Feature | What it does |
|---|---|
| **Weekly cap** | A weekly limit with carry-over that is always recomputed from your entries. |
| **Categories and accounts** | Your own, editable from any form; each category decides whether it counts toward the cap. |
| **Bills and recurring** | Monthly bills you fill in each round, card and pay-later statements that add up by themselves, instalments, plus rent, salary and subscriptions that post themselves. |
| **Insights and Month in review** | Totals, category donut, 8-week trend, and a monthly summary with a reminder on the 1st. |
| **Search and filters** | Activity filtered by period, payment type, direction and outside-the-cap, with a running total. |

### Friends

| Feature | What it does |
|---|---|
| **Split bills** | Tap names per item, split evenly, or treat someone. Tax, service and rounding are shared to the sen. |
| **Friends ledger** | Balances and debts tied to their receipt: edit the receipt and the debts follow. Tap any bill to re-split it, or add a bill by hand for money that was never split. |
| **Collect payment** | One-tap WhatsApp reminder with your pay link and QR. |

### Privacy and the phone

| Feature | What it does |
|---|---|
| **Private by design** | Your own server, no bank login, allowlisted apps only, long numbers masked, location read once per entry and never tracked. |
| **Native touches** | Home-screen widget, Quick Settings tile, launcher shortcut, reminders, fingerprint lock, CSV export. |
| **Updates itself** | Checks your own server for a new build and installs it. Builds are served only to a signed-in phone. |

More detail: [docs/FEATURES.md](docs/FEATURES.md).

## Architecture

```mermaid
flowchart LR
    subgraph Phone["Android phone (Flutter)"]
        UI["UI (Riverpod + go_router)"]
        DB[("Drift / SQLite<br/>offline-first")]
        OCR["ML Kit OCR"]
        RULES["Offline receipt parser"]
        NL["Notification listener<br/>(Kotlin)"]
        LOC["Location + place name"]
        UI --> DB
        UI --> OCR --> RULES
        NL --> UI
        LOC --> DB
    end

    subgraph Edge["Cloudflare (free tier)"]
        W["Worker (Hono, TypeScript)<br/>API + website files"]
        D1[("D1 databases<br/>entries, receipt photos")]
        W --> D1
    end

    WEB["Browser (Flutter web)<br/>SQLite in WebAssembly"]
    WEB <-->|"JWT, sync"| W
    G["Gemini API"]
    GH["Private GitHub repo<br/>version.json + APK"]

    DB <-->|"JWT, sync"| W
    OCR -->|"receipt text"| W
    W -->|"structured JSON"| G
    UI -->|"update check, signed in"| W
    W -->|"read-only token"| GH
```

The phone is the source of truth for the person using it and works fully offline. The Worker stores a copy, parses receipts, serves the website, and keeps the devices in step. Details in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Tech stack

| Layer | Choices |
|---|---|
| Client | Flutter, Dart, Riverpod 3, go_router, Drift (SQLite), Dio, ML Kit text recognition, local_auth, flutter_local_notifications, home_widget, geolocator, geocoding, flutter_image_compress |
| Backend | Cloudflare Workers, Hono, D1 (SQLite), TypeScript |
| AI | Gemini structured output (JSON schema) with a deterministic reconciliation step |
| Security | PBKDF2 password hashing, JWT sessions, optional TOTP two-factor, login rate limiting, secrets kept out of source |
| Delivery | Signed release APKs, GitHub Releases as an update feed, PowerShell release script |

## Engineering highlights

- **Money is never a float.** Every amount is an integer number of sen. Splits use largest-remainder allocation so shares always add up to the receipt exactly.
- **Don't trust the model.** Gemini output is passed through a reconciliation step (`worker/src/receipt.ts`) that enforces quantity x unit price, copies only printed tax lines, and flags totals that do not match, instead of silently "fixing" them.
- **Offline first, sync that cannot double-post.** Entries have client-made UUIDs and soft deletes, so syncing twice never duplicates. Recurring entries use fixed ids per item and month. Settings-like data (savings goal, shop rules, remembered cards, reminder switches) syncs as one merged document.
- **Two devices, no lost edits.** The friends ledger and settings use a three-way merge against the last agreed copy, and the server turns away a write made from an outdated one. Tested with two browsers saving at the same moment.
- **Headless save.** Tapping Save on a payment banner starts the app's own Dart code in the background with no screen, so the entry, the home-screen widget, the cap alert and the server are up to date without opening the app. There is one copy of the save logic, and it is idempotent.
- **One purchase, one prompt.** A card payment is often reported by both the bank and Google Wallet. The Kotlin rules merge them into one detection and are unit tested.
- **Derived, not stored.** The weekly carry-over, card statements and monthly bill rounds are computed from entries every time, so they can never drift out of date and need no scheduled jobs.
- **Pure, tested core.** Split maths, carry-over, duplicate detection, recurring schedules, the notification and screenshot parsers and the update parser are plain Dart with unit tests and no Flutter dependency.
- **Private by design.** Payment detection uses an allowlist of apps, masks long numbers before logging, never logs personal messages, and keeps everything on the device.
- **Security by default.** All routes except `/health` and `/auth` require a token. CSV export neutralises spreadsheet formula injection. See [docs/SECURITY.md](docs/SECURITY.md).
- **Zero-cost operations.** The whole system runs on free tiers. Placement is pinned to Singapore to avoid Gemini region blocks.

## Project structure

```
cukup/
├── app/                     Flutter app (Android and web)
│   ├── lib/
│   │   ├── core/            Pure logic: splits, ledger, carry, parsing, CSV
│   │   ├── data/            Database, API client, sync, OCR, notifications
│   │   ├── features/        Screens and widgets
│   │   └── theme/
│   ├── test/                Unit tests
│   ├── web/                 Page shell, security headers, SQLite for the browser
│   └── android/             Widget, shortcuts, notification listener, Quick Settings tile, installer provider
├── worker/                  Cloudflare Worker API
│   ├── src/                 Routes, auth, TOTP, receipt reconciliation
│   ├── migrations/          D1 schema and seed
│   └── scripts/             Password, 2FA and secret-rotation helpers, tests
├── scripts/release.ps1      Build, sign and publish an OTA release
├── scripts/release-web.ps1  Build the website and deploy it with the Worker
├── scripts/export-public.ps1  Builds this public copy with placeholders
└── docs/                    Architecture, features, API, setup, security
```

## Getting started

You need Flutter, Node 20+, a free Cloudflare account and a free Gemini API key.

```bash
# 1. Backend
cd worker
npm install
npx wrangler d1 create cukup            # copy each database_id into wrangler.toml
npx wrangler d1 create cukup-photos
npx wrangler d1 migrations apply cukup --remote
npx wrangler d1 migrations apply cukup-photos --remote
node scripts/hash-password.mjs "a long password"   # prints the hash
npx wrangler secret put APP_PASSWORD_HASH
npx wrangler secret put JWT_SECRET
npx wrangler secret put GEMINI_API_KEY

# 2. Website and API, online together
cd ../app && flutter pub get
flutter build web --release --no-web-resources-cdn
cd ../worker && npx wrangler deploy

# 3. Android app
cd ../app
# set apiBase in lib/core/config.dart to your Worker URL
flutter run
```

The full walkthrough, including signing, 2FA and OTA releases, is in [docs/SETUP.md](docs/SETUP.md).

### Tests

```bash
cd app && flutter analyze && flutter test
cd worker && npm run typecheck && node scripts/receipt.test.mjs
```

## Documentation

| Document | What is in it |
|---|---|
| [Features](docs/FEATURES.md) | Every feature and how it behaves |
| [Architecture](docs/ARCHITECTURE.md) | Components, data model, sync, receipt pipeline, split maths |
| [API reference](docs/API.md) | Worker endpoints |
| [Setup](docs/SETUP.md) | Deploy the backend, build the app, ship updates |
| [Security](docs/SECURITY.md) | Threat model and protections |
| [Changelog](docs/CHANGELOG.md) | What each release changed |
| [Roadmap](docs/ROADMAP.md) | What is planned next |

## Notes on this repository

This is a public, sanitised copy of a personal project. The deployed backend URL, database id, personal payment QR and pay link, signing keys and my own seed data are intentionally not included; placeholders mark where to add yours. Prebuilt APKs are not published.

## Author

**Liew Yu Yuan**, Computer Science (Data Analytics) student at Asia Pacific University and freelance web developer based in Kuala Lumpur.
[GitHub](https://github.com/Liew2005)

## License

[MIT](LICENSE)
