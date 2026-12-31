import '../data/db.dart';
import 'bills.dart' show isBillEntry;
import 'pay_notif.dart';
import 'time.dart';

/// How close in time two reports of the same amount must be to ask whether they are one payment.
const sameWindow = Duration(hours: 2);

bool isDetectedEntry(Txn t) => t.id.startsWith('det-');

/// Logged by itself on a set day, so it says nothing about when it was paid. A bill you marked paid does.
bool isAutomatic(Txn t) => t.source == 'recurring' && !isBillEntry(t.id);

/// The entry that may be the same payment, logged the other way: [detected] true looks for one you logged yourself when a
/// notification is being saved, false for a saved notification when you log one yourself. Same amount (or whole bill),
/// logged within two hours of [at] and dated within a day of [date]. The closest in time wins.
Txn? findSameNow(List<Txn> recent, {required int cents, required DateTime at, required String date, required bool detected}) {
  Txn? best;
  Duration? gap;
  for (final t in recent) {
    if (t.deletedAt != null || t.direction != 'spend' || isAutomatic(t) || isDetectedEntry(t) == detected) continue;
    if (t.amountCents != cents && t.receiptTotalCents != cents) continue;
    if (daysBetween(t.spentAt, date).abs() > 1) continue;
    final made = DateTime.tryParse(t.createdAt);
    if (made == null) continue;
    final g = made.difference(at).abs();
    if (g > sameWindow || (gap != null && g >= gap)) continue;
    best = t;
    gap = g;
  }
  return best;
}

/// The noticed payment still waiting for a Save that may be what is being logged by hand now.
Detected? findWaiting(List<Detected> waiting, {required int cents, required DateTime at, required String date}) {
  Detected? best;
  int? gap;
  for (final d in waiting) {
    if (d.cents != cents || daysBetween(d.date, date).abs() > 1) continue;
    final g = (d.at - at.millisecondsSinceEpoch).abs();
    if (g > sameWindow.inMilliseconds || (gap != null && g >= gap)) continue;
    best = d;
    gap = g;
  }
  return best;
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9一-鿿]'), '');

/// An existing entry that looks like the one about to be saved, or null.
/// A match is the same reference, or the same amount at the same shop within 36 hours
/// (the same day, or the day before or after, so a late-night entry still matches).
/// [recent] is any list of entries; deleted ones and [ignoreId] are skipped.
Txn? findDuplicate(List<Txn> recent, {required String merchant, required int amountCents, required String date, String? reference, String? ignoreId, String direction = 'spend'}) {
  final key = _norm(merchant);
  for (final t in recent) {
    if (t.id == ignoreId || t.deletedAt != null || t.direction != direction) continue;
    if (reference != null && reference.isNotEmpty && t.reference == reference) return t;
    if (t.amountCents == amountCents && key.isNotEmpty && _norm(t.merchant) == key && daysBetween(t.spentAt, date).abs() <= 1) return t;
  }
  return null;
}

/// The one entry that may be the payment behind a scanned receipt although the shop reads differently: wallets often name
/// the company, receipts the shop. Null when there is none, or several to choose from.
Txn? findSamePayment(List<Txn> recent, {required int totalCents, required String date}) {
  final same = [
    for (final t in recent)
      if (t.deletedAt == null && t.direction == 'spend' && t.source != 'scan' && t.amountCents == totalCents && daysBetween(t.spentAt, date).abs() <= 1) t,
  ];
  return same.length == 1 ? same.single : null;
}

/// Money left under the cap for a finished week, or null when there is nothing to sweep (over the cap, exactly on it, or no cap).
int? sweepable({required int capCents, required int spentCents}) {
  if (capCents <= 0) return null;
  final left = capCents - spentCents;
  return left > 0 ? left : null;
}

/// 0..1 progress toward a savings goal.
double goalProgress({required int savedCents, required int targetCents}) => targetCents <= 0 ? 0 : (savedCents / targetCents).clamp(0, 1).toDouble();
