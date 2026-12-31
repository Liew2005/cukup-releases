# Setup

## Requirements

- Flutter (stable) and the Android SDK
- Node.js 20+
- A free Cloudflare account
- A free Gemini API key (for receipt parsing; the app still reads receipts offline without it)
- For OTA releases: the GitHub CLI (`gh`) signed in, and a private GitHub repo to hold APKs

## 1. Backend

```bash
cd worker
npm install
npx wrangler login
npx wrangler d1 create cukup
npx wrangler d1 create cukup-photos
```

Copy each printed `database_id` into its block in `worker/wrangler.toml` (receipt photos live apart from the entries, so they can never fill up the same database). Then create the schema and seed data:

```bash
npx wrangler d1 migrations apply cukup --remote
npx wrangler d1 migrations apply cukup-photos --remote
```

An hourly job (`[triggers]` in `wrangler.toml`) moves photos from the older layout and clears those of long-deleted entries.

Set the secrets:

```bash
node scripts/hash-password.mjs "a password of 10+ characters"
npx wrangler secret put APP_PASSWORD_HASH     # paste the printed hash
npx wrangler secret put JWT_SECRET            # any long random string
npx wrangler secret put GEMINI_API_KEY
npx wrangler deploy
```

`wrangler deploy` prints your Worker URL.

### Optional: two-factor login

```bash
node scripts/setup-2fa.mjs          # shows a secret to add to an authenticator app
node scripts/setup-2fa.mjs --off    # turn it off again
```

### Rotating the password and signing key

```bash
node scripts/rotate-secrets.mjs
```

### Local development

Create `worker/.dev.vars` (git-ignored) with `APP_PASSWORD_HASH`, `JWT_SECRET` and optionally `GEMINI_API_KEY`, then run `npm run dev`.

## 2. App

1. In `app/lib/core/config.dart` set `apiBase` to your Worker URL, `defaultPayLink` to your payment link, and `updateFeed` to your releases repo (or empty to turn update checks off).
2. Replace `app/assets/tng_qr.png` with your own payment QR (used in friend payment reminders).
3. Run:

```bash
cd app
flutter pub get
flutter run
```

If you change the Drift schema, regenerate code with `dart run build_runner build`.

### Signing a release build

Create a keystore and `app/android/key.properties` (both git-ignored):

```
storePassword=...
keyPassword=...
keyAlias=...
storeFile=../cukup-release.jks
```

Back the keystore up. If it is lost, installed copies can no longer be updated in place.

### Turning on payment detection

Open Settings > Detect payments and allow notification access. Because the app is installed outside the Play Store, Android may first show "Restricted setting": open App info for Cukup, tap the three dots, choose "Allow restricted settings", then try again.

## 3. Shipping an update

```powershell
.\scripts\release.ps1 -Name 2.3.1 -Notes "What changed" -Repo your-name/your-private-builds-repo
```

Releases go to a **private** repo; the Worker hands builds to signed-in phones. Once: create a fine-grained GitHub token with read-only "Contents" access to that repo only, run `npx wrangler secret put GITHUB_TOKEN` and paste it, and set `RELEASES_REPO` in `wrangler.toml` to the repo's owner/name.

Apply any new migrations first (`npx wrangler d1 migrations apply cukup --remote`) and deploy the Worker, because a new app version may rely on them. The script stops if the repo is public, bumps the build number, builds a signed arm64 APK, and creates a GitHub release containing the APK and `version.json`. Installed apps offer the update from Settings.

## The website

```powershell
.\scripts\release-web.ps1
```

Builds the site and deploys it with the Worker; open your Worker's address. `-BuildOnly` stops before going online. `wrangler dev` and `wrangler deploy` need `app/build/web` to exist, so build once first. After upgrading drift, copy `drift_worker.js` and `extension/devtools/build/sqlite3.wasm` from the package into `app/web`.

## Publishing the source

`scripts/export-public.ps1` writes a copy of the committed files to a sibling folder with the Worker URL, database id, pay link, payment QR and personal seed data replaced by placeholders, then scans the result and stops if anything personal is left.

## Tests

```bash
cd app && flutter analyze && flutter test
cd worker && npm run typecheck && node scripts/receipt.test.mjs
```

`worker/scripts/smoke.test.mjs` and `parse.test.mjs` are integration tests that run against `wrangler dev`; the header of each file explains how to start it.
