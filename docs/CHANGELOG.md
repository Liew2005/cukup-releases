# Changelog

Installed apps update themselves from the release feed. Each release lists the build number Android sees.

## 2.7.0 (build 24), 31 December 2026

**Cukup on your laptop**
- A website version, at your server's own address: Home, Quick add, Activity, Bills, Accounts, Insights and Friends, with the same data as the phone. Sign in with your Cukup password. Signing out removes everything from that browser.
- Payment detection, reading receipts, reminders, the widget and the fingerprint lock stay on the phone. A receipt photo can be seen on the website, not added.
- In Quick add the amount can be typed on a keyboard.

**Two devices**
- Friends: changes made on the phone and the website at the same time are put together. Before, the newest copy replaced the other. The same goes for shop rules, bill names and other small settings.
- Coming back to Cukup syncs when the last sync is over a minute ago (was five).

## 2.6.1 (build 23), 30 December 2026

- Instalments that were running already: say how many payments you have made, and the next one is numbered from there. The latest payment can be added to your spending with its date and account.
- The "Deleted" message with Undo closes by itself again after a few seconds.

## 2.6.0 (build 22), 30 December 2026

**Bills**
- Add any monthly bill by name. On the 10th each goes back to RM 0 for you to enter the new amount; one you have not paid stays until you do.
- Marking a bill paid adds it to your overall spending on the day and the account you paid with. It never counts in your week. Undo, or deleting the entry, makes the bill unpaid again.

**Card and pay-later statements**
- Give each credit card and pay-later account (SPayLater, Atome) a statement day and a due day. Its bill builds up from your purchases and closes on the statement day; later purchases go on the next one.
- Paying a statement adds only what was not counted yet: instalments, fees and interest. Purchases counted when you bought them.

**Instalments**
- Add something you are paying off, or open a purchase and tap "Pay in instalments". The payments land on the account's next statements. The purchase itself stops counting, in the week and overall.

**Changed**
- Unpaid SPayLater bills from earlier versions join the statement due in the same month once SPayLater has its dates.
- The savings goal and its weekly offer are hidden for now. Everything saved is kept.

## 2.5.0 (build 21), 24 December 2026

**Log a purchase from a screenshot**
- For online orders that send no payment notification, such as SPayLater. Turn on Settings > Detect payments > "Notice payment screenshots", then take a screenshot of the order page: a banner offers to log it, and Check and save opens filled in.
- The payment method is suggested when the page names one of your accounts. When it does not, nothing is picked and Save asks.
- Sharing a screenshot to Cukup goes to the same page and now reads order pages: the final total instead of a subtotal, items, order number and how it was paid.
- A page that shows only yuan never becomes a ringgit amount: the note says what the page shows and you enter what you paid.
- No banner when the same payment was just noticed from its notification.

**Emergency fund**
- Add money and Take out, with a date and a note, and a History where every add, take-out and weekly sweep can be changed or deleted. None of it counts as spending.

**Check my data** no longer lists scans without a photo. A photo is optional, so there is nothing to fix.

## 2.4.1 (build 20), 24 December 2026

**Receipt photos**
- Any spending entry can have a receipt photo: open it and tap "Add receipt photo", from the camera or the gallery. It is optional and never asked for.
- Scanning the receipt of a payment that is already logged offers to add the photo to that entry instead of making a second one, also when the wallet and the receipt name the shop differently.
- If a photo cannot be kept, Cukup says so.
- A photo you just removed no longer comes back until the next sync.

**Nothing logged twice**
- When you log a payment yourself and Cukup also noticed it, it asks whether they are the same payment (same amount, within two hours), whatever the shop is called. "Same payment" keeps one entry.
- Tapping Save on the banner for something you logged already no longer makes a second entry. It waits on Home and a notification says why.

**Nothing lost**
- Leaving Check and save with an unsaved receipt asks first.
- A photo taken just before Android closed the app is picked up again when Cukup reopens.
- A new card that could not be added to your accounts while offline is added on a later sync.
- Undoing a delete also brings back a receipt photo that was still waiting to upload.
- Payments still waiting for an answer stay on Home even when the detection log is trimmed.
- If only the friends part of a split fails, Cukup says the entry was saved instead of "Nothing was changed".

**Check my data** (Settings > Data)
- Compares the phone with your server: entries, waiting or refused changes, and receipt photos. Fix sends and fetches what is missing.
- Lists entries that may be the same payment, scans without a photo, and whether detection, reminders and updates work.

**Also fixed**
- An update check that fails says so, with the reason, instead of "You have the latest version".
- The evening reminder and the Sunday summary keep coming when Cukup is not opened for a few days.
- After Later, the banner drops down again if Android blocks the full-screen card.
- App lock can be opened with your Cukup password when the phone's own lock cannot be used.

## 2.4.0 (build 19), 23 December 2026

**Accounts**
- Your payment methods are now accounts: cards you slide through, each with what you spent this month or in all, its share of the total and the entries behind it.
- An account has a name, type, bank, last 4 digits and a colour. The full card number is never asked for or kept.
- A small row of the cards sits on Home, above Quick add. The week chart moved below it.
- Renaming an account renames it on its old entries too, so its total stays whole. Google Wallet payments still find a renamed card.
- Entries of deleted accounts stay, together on one grey card.
- Hold a card to move, edit or delete it.

**Smaller things**
- Filled buttons use Cukup's own font, like everything else.

## 2.3.0 (build 18), 23 December 2026

A full read of the code, and everything it turned up.

**Your data**
- An entry your server refuses is no longer forgotten. It stays in the queue and shows as "needs attention" on Home and in Settings, with the reason and Try again. The first sync after this update also finds and sends entries your server is missing.
- One entry the server has trouble with no longer holds up the others.
- A payment is only marked as done when its entry was really saved.
- A change to the friends ledger made during a sync always reaches the server.
- Deleting a category moves the shops that used it to Other as well.
- Long names, receipts with over 100 rows and edited splits are made to fit instead of being refused.

**Your numbers**
- A category's "stays out of the weekly cap" setting is now always followed, also when you save from the banner. Home asks once about past entries that were counted by mistake.
- The home-screen widget, reminders and cap rule keep up with your changes while the app is open.
- A new week starts from zero even if the app was never closed.
- A discount is spread over the whole bill instead of landing on you.
- Each week keeps the cap it had, so changing the cap does not rewrite the past.

**Payment card and detection**
- Two payments close together no longer cover each other: the next card opens when you answer the first. Three or more waiting come as one list with Later for all.
- If Android blocks the card, the banner drops down instead.
- Later survives a restart. The 9 pm check covers everything since 9 pm the day before, and the "Anything to log?" nudge stays away when it has something to say.
- Split bill from a payment goes back to the app you were in, uses the place where you paid, and walking away from it counts as Later.
- "You paid RM 12, earned 12 points" is a payment. Two wallets with the same amount are two payments. An old notification that comes back is not a new one.
- Settings > Detect payments shows when it last heard a notification.

**Sign-in, server and storage**
- Regular use keeps you signed in. If a sign-in does run out, you can keep logging and only sync waits.
- Receipt photos have their own database (500 MB), and Settings shows how full it is. Photos of entries deleted over 30 days ago are cleared.
- Receipt reading answers within 12 seconds and moves on from a slow or cut-off model. The offline reader handles "Total (incl. SST)", "Total savings" and "5.00-".
- A sync is one request instead of eight.
- Android no longer copies the app's data to a Google backup. Updates only download from your own server.

**Smaller things**
- Save no longer waits for your location. Receipt photos from a split payment show on the entry. Editing an even split opens the split. Save buttons cannot get stuck or save twice.
- A deleted friend's share in an old split stays "not yours, not owed".
- Undo for a removed friend payment. A SPayLater bill can be brought up to date when you buy more. A dot on Settings when an update is ready.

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
