# API reference

A single-user JSON API served by a Cloudflare Worker. Amounts are integer cents. Dates are `YYYY-MM-DD` (Malaysia time) and timestamps are ISO 8601 UTC.

All routes except `/health` and `/auth/*` need `Authorization: Bearer <token>`.

Errors look like `{ "error": "code", "message": "Human readable text" }`.

## Public

| Method | Path | Description |
|---|---|---|
| GET | `/health` | Liveness check. |
| GET | `/auth/config` | Tells the login screen whether to ask for a two-factor code. |
| POST | `/auth/login` | Body `{ "password": "...", "code": "123456" }` (code only when 2FA is on). Returns `{ token, expires_in }`. |

Login is rate limited to 5 failures per IP per 15 minutes, and 60 in all (`429 too_many_attempts`). The error never says whether the password or the code was wrong. Tokens are HS256 JWTs valid for 30 days. Once a token is over 7 days old, answers carry a fresh one in the `X-New-Token` header, so regular use keeps a phone signed in.

## Sync

| Method | Path | Description |
|---|---|---|
| GET | `/sync` | Everything a phone fetches, in one answer: categories, payment methods, settings, entries, bills, repeating items, ledger and app state. `updated_since` limits entries to newer ones. `ledger_at` is the ledger copy the phone has; when it is still the newest, the document is left out and `same` is true. |

## Transactions

| Method | Path | Description |
|---|---|---|
| GET | `/transactions` | List entries. Filters: `from`, `to` (dates), `direction`, `updated_since` (for sync), `include_deleted`, `limit`. |
| GET | `/transactions/:id` | One entry with its items. |
| PUT | `/transactions/:id` | Create or replace an entry. The id is a client UUID, so the call is idempotent. |
| DELETE | `/transactions/:id` | Soft delete. |

Entry fields: `spent_at`, `merchant`, `amount_cents`, `direction` (`spend`/`income`), `receipt_total_cents`, `tax_cents`, `category_id`, `payment_type` (`cash`, `debit`, `credit_card`, `spaylater`, `ewallet`), `payment_method` (the method's name, optional), `counts_toward_cap`, `note` (shown as the description), `source` (`scan`, `manual`, `quick`, `import`, `recurring`), `reference`, `confidence`, `lat` and `lng` (where the phone was, optional), `place` (its readable name, optional), and up to 100 `items` of `{ id, name, price_cents, included }`. Amounts are capped at RM 1,000,000.


## Reference data

| Method | Path | Description |
|---|---|---|
| GET | `/categories` | Spending and income categories, with `cap_default` (does spending here count toward the weekly cap by default). |
| POST | `/categories` | Body `{ name, kind, cap_default }`. Names are unique (case-insensitive), up to 40 categories. |
| PUT | `/categories/:id` | Rename, reorder (`sort_order`) or change `cap_default`. "Other" and "Other income" cannot be renamed. |
| DELETE | `/categories/:id` | Moves the category's entries, repeating items and shop rules to "Other" / "Other income", then removes it. The two fallbacks cannot be deleted. |

## Payment methods (accounts)

The app calls these accounts. The route kept its older name so earlier versions go on working.

| Method | Path | Description |
|---|---|---|
| GET | `/payment-methods` | Your accounts: `{ id, name, type, sort_order, bank, last4, color, wallet_name }`. Starts with E-wallet, Debit, Credit card, Cash and SPayLater. |
| POST | `/payment-methods` | Body `{ name, type }`, plus optional `bank`, `last4` (exactly 4 digits), `color` (`red`, `blue`, `teal`, `plum`, `olive`, `grey`, `forest`) and `wallet_name` (what Google Wallet calls the card). `type` is `cash`, `debit`, `ewallet`, `credit_card` or `spaylater`. Names are unique (case-insensitive), up to 40 accounts. |
| PUT | `/payment-methods/:id` | Change any of those, or `sort_order`. Fields left out keep their value. A new name is also put on the account's entries and repeating items; `renamed_at` in the answer is the time they were given. |
| DELETE | `/payment-methods/:id` | Removes it from the list. Entries keep the name they were saved with. The last method cannot be deleted. |

| GET, PUT, DELETE | `/bills`, `/bills/:id` | Bills such as SPayLater. |
| GET, PUT, DELETE | `/recurring`, `/recurring/:id` | Repeating income and spending. |
| GET, PUT | `/settings`, `/settings/:key` | Weekly cap, reminder times and similar settings. |

## Friends ledger

| Method | Path | Description |
|---|---|---|
| GET | `/ledger` | The ledger document and its `updated_at`. `404` if none yet. |
| PUT | `/ledger` | Store the ledger. Validated, limited to 900 KB, last write wins. `on_top_of` (optional) is the `updated_at` of the copy it was made from. If the server copy is newer, or is not that one, it returns `{ "stored": false, "doc": ..., "updated_at": ... }` so the client can merge and try again. |

## App state

| Method | Path | Description |
|---|---|---|
| GET | `/state` | Settings-like data that is not an entry (savings goal and sweeps, shop rules, remembered cards, reminder switches, pay link) as `{ doc, updated_at }`. The document is `{ "v": 1, "kv": { key: value } }` with text values. |
| PUT | `/state` | Store the document. Validated and capped at 400 KB. The phone merges before writing; if the server copy is newer it returns `{ "stored": false, doc, updated_at }`. |

## App updates

Signed-in only. Builds are kept in a private GitHub repo and passed through the Worker.

| Method | Path | Description |
|---|---|---|
| GET | `/update/latest` | The newest build's `version.json` (`build`, `name`, `notes`, `apk`), with `apk` pointing at `/update/apk`. 503 when `GITHUB_TOKEN` or `RELEASES_REPO` is not set. |
| GET | `/update/apk` | The newest build's APK, streamed. |

## Receipts and export

| Method | Path | Description |
|---|---|---|
| POST | `/parse-receipt` | Body `{ "text": "<OCR text>" }`. Returns items (with `qty` and `unit_cents`), `service_cents`, `sst_cents`, `tax_cents`, total, merchant, date and a confidence value. |
| GET | `/transactions/:id/receipt` | The entry's receipt photo as `image/jpeg`, or 404 when it has none. |
| PUT | `/transactions/:id/receipt` | Body is the JPEG itself (`Content-Type: image/jpeg`, under 1 MB). The entry must exist. Replaces any earlier photo. |
| DELETE | `/transactions/:id/receipt` | Removes the photo. |
| GET | `/photos/usage` | How much of the photo database is used. |
| GET | `/photos/ids` | The ids of the entries that have a receipt photo, for the app's Check my data. |
| GET | `/export.csv` | All entries as CSV. Cells that start with `=`, `+`, `-` or `@` are prefixed to prevent spreadsheet formula injection. |
