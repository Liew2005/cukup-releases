# Features

## Capture

**Receipt scan.** Photograph a receipt; text is read on the phone and structured by the server (or by offline rules when there is no connection). The review screen shows every line as quantity x unit price, lets you edit names, quantities and prices, and lets you edit or add tax and service charge. A red warning appears when items plus charges differ from the receipt total by more than 10 sen. A duplicate check asks before saving something that looks like an entry you already have (same reference, or same amount at the same shop within 36 hours). Leaving before saving asks first, and a photo taken just before Android closed the app is picked up when it reopens.

**Payment detection.** Turn on Settings > Detect payments and Cukup notices when TNG eWallet, ShopeePay, Grab, Google Wallet or a bank app (AmBank, UOB, HSBC, CIMB, GXBank, Ryt Bank, HLB) reports a payment, including bank text messages. A banner drops from the top of the screen with the amount and shop, the category Cukup would use, how it was paid, and two buttons: Save and Delete. **Nothing is recorded until you tap Save.** Tapping the banner itself opens a Confirm sheet where the amount, shop, category, payment type and the weekly-cap switch can be changed first. Anything not answered waits in a "Did you pay these?" card on Home; with more than five, "Show all" opens the full list in a sheet.

- **Google Wallet taps** carry the shop name and the card. The first time a card appears the banner asks Credit or Debit and remembers the answer for that card.
- **One purchase, one prompt.** A card payment is often reported by both the bank and Google Wallet. A second app of another kind (a bank and a wallet, never two wallets) reporting the same amount within 5 minutes is merged into the first, and fills in the shop name if the first one had none.
- **Ignored:** money coming in, top-ups, codes, adverts and failed payments.
- **Saved straight away.** Tapping Save on the banner creates the entry in the background, updates the home-screen widget, re-checks the cap alert and syncs, without opening the app. If Android will not run the background step, the entry is created the next time the app opens instead.
- **No doubles:** a saved entry uses a fixed id, so the same detection can never be saved twice. When you also logged the payment yourself (same amount, within two hours, under any shop name), Cukup asks whether it is the same one: "Same payment" keeps your entry and gives it the place if it had none. The banner cannot ask, so a Save there waits on Home for your answer and a notification says so.
- **Ask right after I pay** (off until you turn it on): a full-screen card opens over whatever app you are in as soon as the payment is detected, with Save, Split bill, Delete and Later. Back does not close it. It opens about 6 seconds after the payment notification, so the wallet or bank app can show its confirmation page first, and the banner stays quiet in the shade while the card is on. If the card is covered within 20 seconds of opening, it comes back once. Later asks again after 10 minutes, also after a restart. If the phone is locked it waits until you unlock. Payments that arrive while a card is open wait their turn, and three or more come as one list with Later for all. If Android blocks the card, the banner drops down instead. Android needs "Display over other apps" for this; Settings > Detect payments takes you there.
- **Split bill from the payment:** the camera opens for the receipt, then Check and save starts with the payment's amount, date and payment method. Tick who had each item; what you paid is the total that gets split (a note shows when the receipt total differs). It saves as that payment, so it is never logged twice, and each friend's share goes on their page. No receipt? Split evenly instead.
- **Evening check:** at 9 pm, one reminder if any payment since 9 pm the day before is still unanswered (Settings > Detect payments, on by default).
- **Transparent:** Settings shows exactly what was read, merged and skipped, with long numbers hidden, and can share that list to help tune the rules.

**Receipt photo.** The scanned photo (or shared screenshot) is kept with the entry: shrunk to about 900 px across, stored in the app's private folder and uploaded to your server, so another phone downloads it the first time the entry is opened. Entry details show it with a tap to view full screen and pinch to zoom, and "Remove photo" deletes it from both. A scan that is cancelled throws its photo away.

- **On any entry, if you like.** Every spending entry has "Add receipt photo (optional)", from the camera or the gallery. Nothing ever requires one.
- **Scanned after paying?** When the payment is already logged, Check and save offers to add the photo to that entry instead of saving it twice. It matches the same shop and amount, or the only entry with the same amount within a day.

**Where you paid.** Settings > "Save where I paid" (off until you turn it on). Each new spending entry from Quick add, Add entry or Check and save notes where the phone was, found while you fill in the form; Save does not wait for it, and a place that arrives later is added to the entry. A payment detected while Cukup is closed gets the place where the notification arrived, which needs location set to "Allow all the time"; Settings explains the step and shows whether it is done. The position is turned into a place name such as "Jalan Reko, Kajang" (offline, the name is filled in on a later sync), and entry details show it under "Where you were" with an Open in Maps button. Editing an entry keeps its original place. Location is read once per entry and never tracked.

**Payment screenshots.** For purchases that send no notification, such as an online order paid with SPayLater.

- **From the banner.** With Settings > Detect payments > "Notice payment screenshots" on, taking a screenshot of an order or payment page brings up "Log this? RM 45.90" with Check and save, and Not this. Only pages with an amount and payment wording (English, Malay or Chinese) get one; product pages, chats and Cukup's own screens do not. There is no banner when the same amount was noticed from a notification in the last 10 minutes. Off until you turn it on. It needs notification access and access to all photos.
- **From the share sheet.** Share any payment or order screenshot to Cukup. This works without either permission.
- **What is filled in:** shop, final amount, date, items, order number and category, read by the server, or on the phone when there is no connection.
- **How you paid** is suggested only when the page names one of your accounts, by name or card digits. Otherwise nothing is picked and Save asks.
- **Other currencies:** a page that shows only yuan leaves the amount empty and tells you what it says. Cukup never converts.
- The screenshot is kept with the entry like a receipt photo. Your own copy stays in the gallery.

**Quick add.** Type where, add a description if you like, pick a category and how you paid, key in the amount and save. The amount, keypad and Save stay pinned at the bottom of the screen. Typing a shop you have used before brings back its category and payment method. Splitting with friends is behind a "Split with friends" switch, off by default.

**Manual entry.** "More options" (or Add entry) is the full form, for spending or income: amount, where (or from), description, category, payment method, date. Every entry form has the same Description box right under Where, and the description shows under the shop name in Activity and on Home.

**Counts toward weekly cap.** Add, Quick add, Check and save and the Confirm sheet have a switch for whether an entry counts toward the weekly cap. Its starting position comes from the category (off for Bills by default), and your own choice is kept when you edit. Pay-later purchases never count, because they are repaid through their statement in Bills.

**Custom categories.** Settings > Categories lists spending and income categories. Add your own, rename, drag to reorder, and set whether each one counts toward the weekly cap. The same can be done on the spot from any entry form: "+ New" at the end of the category chips adds one, and holding a chip opens rename and delete. Deleting a category moves its entries, repeating items and shop rules to Other (or Other income), so nothing is lost. Categories live on the server, so changes need a connection.

**Accounts.** Each card, wallet and cash is an account, such as "AmBank Visa", "Maybank debit" or "TNG". On the Accounts screen (Home > Accounts, or Settings) they are cards to slide through, each with what you spent this month or in all, its share of the total, and the entries behind it. "Add spending" opens Quick add with that account picked. Hold a card to move, edit or delete it.

- **Details:** name, type, bank, last 4 digits and a colour. Only the last 4 digits are kept; a full card number that is pasted is cut down on the spot, and the server refuses anything longer.
- **Type** (cash, debit, e-wallet, credit card, SPayLater) keeps the rules: SPayLater stays out of the weekly cap.
- **Totals** are spending only, with your own share of split bills, so all cards add up to the overall total.
- **Renaming** an account renames it on its entries too. **Deleting** one keeps its entries, together on a "Deleted accounts" card; adding an account with the same name brings them back.
- **Google Wallet:** a card you answer "credit" or "debit" for is added as an account by itself, and its payments still find it after you rename it.

Changing accounts needs a connection. Insights lists spending by account.

## Plan

**Weekly cap.** A weekly limit with a progress view, an even-pace line (cap / 7) and a "safe to spend per day" figure. Overspending carries forward into later weeks, at most a fixed share of the base cap per week; the switch is in Settings.

**Bills.** Your own monthly bills, such as rent, internet or gym. Each round runs from the 10th to the 9th: on the 10th every bill goes back to RM 0 and waits for the new amount. A bill that is still unpaid stays on the list. Reminders come 3 days before, 1 day before and on the day. Marking a bill paid makes a spending entry in the Bills category, on the day and account you paid with: part of your overall spending, never of your week. If a wallet notification logged the same payment, Cukup asks and keeps one.

**Statements.** Each credit card and pay-later account (SPayLater, Atome) can have a statement day and a due day, set on the account. Its purchases then add up on Bills until the statement day; after that the statement is to pay by the due day, and new purchases go on the next one. The total can be changed to match the real statement. Paying it adds only what was not counted yet (instalments, fees, interest), because purchases counted when they were bought.

**Instalments.** From Bills > Add, or "Pay in instalments" on a card or pay-later purchase: the total to repay, how many payments, how many you have made already, and the statement the next one is on. The latest payment made can be recorded at the same time; earlier ones are not added. The purchase stops counting, and each payment counts when its statement is paid. Removing a plan with nothing paid makes the purchase count again.

**Savings goal.** Hidden since 2.6.0. What was saved is kept.

**Recurring.** Rent, salary and subscriptions that add themselves each month. After the app has been closed for a while it posts every missed month (up to 12) exactly once, and an entry you delete stays deleted.

**Insights.** Income and spending for a chosen period, a donut by category, an 8-week trend and the entries behind each number.

**Month in review.** One screen per month, reachable from Insights: what you spent and how that compares with the month before, money in, what you kept, the top categories with their share, the biggest purchase, how many weeks finished at or under the cap, what was set aside for your goal, and what friends still owe. A reminder on the 1st at 9am opens it on the month that just ended; it has its own switch in Settings.

**Search and filters.** Activity has a search box (shop, note or category), chips for spent / income and category, and a Filters sheet for period (this week, this month, last month or picked dates), payment type and "only outside the weekly cap". When anything is narrowed, a line shows how many entries match and their totals.

## Friends and shared bills

**Split a receipt.** For each item, tap the people who had it. Several people on one item share it evenly. Quantities are split per unit (three plates of rice can go to three different people). Mark a line as a treat and the friend owes nothing, while it counts toward your own spending.

**Split without a receipt.** On Quick add, turn on "Split with friends", pick friends and split evenly, with the same Treat option.

**Fair charges.** Tax, service charge and rounding are shared in proportion to what each person had, so all shares add up to the receipt total exactly.

**Only your share counts.** Your transaction amount, and the weekly cap, use only your share.

**Ledger.** Each friend has a balance, a list of open debts, and recorded payments (applied to the oldest debt first). A friend's WhatsApp number can be saved, picked from the phone contacts or typed.

**Open a bill from a friend.** On a friend's page, tap any bill to open its split screen with who had what filled in, change it, and save: every friend's share is redone. Bills split on Quick add before 2.0.0 reopen as an even split rebuilt from what each friend owes. "Remind" is the same size as "Got paid".

**Add a bill by hand.** On a friend's page, Add bill records money they owe that was not split in Cukup, such as parking you paid or cash they borrowed: what for, amount, date, and an optional note that goes into the reminder. Tap it later to change or delete it. It only changes what they owe you, not your spending.

**Bound to the receipt.** Editing a saved receipt restores who had what and recalculates the debts when you save. Deleting a transaction removes its debts, and Undo restores both.

**Collect.** One tap builds a reminder message with the amount, the bills it covers and your pay link, shares your payment QR, and opens the friend's WhatsApp chat. If a friend pays you and you import their payment screenshot, "A friend paid me" records it against them.

**Deleting a friend** removes their bills and payments. In old splits their share stays as "no longer in Friends": not yours, and not owed.

**Sync.** The ledger syncs to your server as one document, so a reinstall or a new phone keeps it.

## Phone integration

- Home-screen widget showing the cap and this week's spend
- Quick add from a Quick Settings tile (swipe down, one tap) or the launcher shortcut
- Local notifications: bills due, daily nudge, weekly summary, cap alerts (scheduled on the device, so they work offline)
- Fingerprint or PIN app lock, with your Cukup password as the way in when the phone's own lock cannot be used
- CSV export through the share sheet
- In-app updates through your own server, for a signed-in phone only

## Offline behaviour

**What survives a new phone.** Entries, bills, repeating items, categories and the friends ledger always synced. The savings goal and sweeps, shop-to-category rules, remembered cards, reminder switches, the carry-over switch and the pay link now sync too. App lock, notification access and the detection log stay on the phone on purpose.

**What the server refuses.** A change the server does not accept stays on the phone and is listed under "needs attention" (Home and Settings) with the reason, until it is fixed, deleted or accepted. It never blocks the changes behind it.

**Check my data.** Settings > Data > Check my data compares every entry and receipt photo on the phone with the server, and Fix sends or fetches what is missing. It also lists a noticed payment and one you logged yourself that may be the same purchase (open one to delete it, or mark them as different), and whether payment detection, reminders and the update check work. Checking on its own changes nothing.

**Signing in.** Regular use renews the sign-in. If it does run out, everything on the phone keeps working and Home offers "Sign in to sync".

Everything except server sync and AI receipt parsing works without a connection. Receipts fall back to the on-device parser, and changes sync when the phone is next online.
