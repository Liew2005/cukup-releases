# Changelog

Installed apps update themselves from the release feed. Each release lists the build number Android sees.

## 2.1.2 (build 17), 23 December 2026

- The payment card no longer says "Already dealt with" for a payment you just made. It waits for the payment to arrive (up to 5 seconds) and only says that when it really was saved or deleted.
- The card now opens about 6 seconds after the payment, so TNG or your bank app can show its confirmation page first and the card lands on top. While the card is on, the banner waits quietly in the notification shade instead of dropping down, and it is cleared when the card opens. If the card still gets covered right after opening, it comes back once.
- Fixed garbled quotes in Settings > Detect payments.

## 2.1.1 (build 16), 17 December 2026

- Updates now come from your own server, and only to a signed-in phone. Builds move to a private repo, so the app can no longer be downloaded by anyone else.

## 2.1.0 (build 15), 17 December 2026

- **Ask right after I pay** (Settings > Detect payments, off until you turn it on): as soon as a payment is detected, a full-screen card opens over whatever app you are in with Save, Split bill, Delete and Later. Back does not close it. Later asks again after 10 minutes; if the phone is locked, it opens when you unlock. Needs "Display over other apps".
- **Split bill from a payment:** opens the camera for the receipt, then Check and save with the payment's amount, date and payment method filled in. Tick who had what; what you paid is the total that is split, with a note when the receipt says otherwise. Saved as that payment (never twice), with what each friend owes on their page. "No receipt? Split evenly" is there too.
- **Evening check at 9 pm** (on by default): one reminder if any of today's payments are still unanswered.

## 2.0.3 (build 14), 9 December 2026

- Friends: **Add bill** on a friend's page records money they owe that never went through a split (parking you paid, a top-up, cash they borrowed): what for, amount, date and an optional note for the reminder. Tap such a bill to change or delete it. Your own spending does not change.

## 2.0.2 (build 13), 7 December 2026

- Fix: detected payments that were not saved stopped showing on Home in 2.0.0. The card read the payment-method list through a provider that nothing else was watching at app start, and that read could wait forever, so the card never filled. It now reads straight from the phone's database, and shows what is waiting even if another step fails.

## 2.0.1 (build 12), 2 December 2026

- The "Did you pay these?" card on Home: past five payments, "Show all" opens every waiting payment in a sheet over a dimmed Home. Save or Delete each one there; the sheet closes when none are left.

## 2.0.0 (build 11), 2 December 2026

The first major version. It brings together the work planned as v11 and v12.

**Entries**
- Every form (Quick add, Add entry, Check and save, Confirm sheet, income) has a **Description** field, shown under the shop in Activity and in the entry's details.
- **Your own payment methods**, such as "AmBank Visa" or "TNG", each with a type that keeps the rules (SPayLater stays out of the weekly cap). They are managed in Settings > Payment methods, can be added or edited from any form, and appear in Activity filters, Insights and the CSV export.
- **Categories on the spot:** add, rename or delete a category from any form.
- **Quick add** has a "Split with friends" switch instead of always showing the split controls.

**Where you paid** (off until you turn it on)
- Settings > "Save where I paid" notes where you were with each new spending entry.
- Payments detected while Cukup is closed get the spot where the notification arrived. This needs location set to "Allow all the time".
- Entry details show the place under "Where you were", with Open in Maps.

**Receipt photos**
- A scanned receipt or shared screenshot is kept with its entry, shrunk to about 900 px. It is stored on the phone and on your server.
- Entry details show the photo, open it full screen with pinch-to-zoom, and can remove it.

**Friends**
- Tap a bill on a friend's page to open its split and change who had what.
- Remind and Got paid are the same size.

**Server**
- Migrations `0006_payment_methods.sql` and `0007_location_photos.sql`.
- New routes: `/payment-methods`, and `/transactions/:id/receipt`.

**Upgrade notes**
- The phone database moves from schema 4 to 6 on first launch. Existing entries are kept.
- Bills split on Quick add before 2.0.0 reopen as an even split. A treat on one of them will not show as a treat.

## 1.0.0 (build 10), 18 November 2026

- Quick add is a clean form again, with the keypad and Save pinned to the bottom.
- Saving from a payment banner creates the entry straight away, even with the app closed.
- Activity search and filters, with a total for what is shown.
- Month in review, with a reminder on the 1st.
- The savings goal, shop categories, remembered cards and reminder switches sync to your server.

## 1.0.0 (build 9), 14 November 2026

- Payment banners ask you to confirm before anything is saved.
- Google Wallet taps and AmBank are detected.
- Custom categories.

## 1.0.0 (build 8), 13 November 2026

- Friends and bill splitting.
- Payment detection from wallet and bank notifications.
