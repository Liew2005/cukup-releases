import '../data/db.dart';
import 'pay_types.dart';
import 'txn_filter.dart';

/// Card colours, by the name the server keeps. White text is readable on all of them.
const accountColors = {'red': 0xFFA23B22, 'blue': 0xFF25466F, 'teal': 0xFF0E5A55, 'plum': 0xFF5B3553, 'olive': 0xFF6A5314, 'grey': 0xFF3C4743, 'forest': 0xFF0E3B32};
const deletedColor = 0xFF66706B;

/// The colour picked for an account, or one that goes by its number until you pick.
String colorKeyOf(PayMethod a) => accountColors.containsKey(a.color) ? a.color! : accountColors.keys.elementAt(a.id.abs() % accountColors.length);

/// The last 4 digits a card's name ends in ("RHB Visa ••4242"), if it does.
String? endDigits(String name) => RegExp(r'\D(\d{4})$').firstMatch(name)?.group(1);

/// The name without the digits at its end, for a card that already shows them in its corner.
String shownName(String name, String? last4) {
  if (last4 == null || last4.isEmpty || !name.endsWith(last4)) return name;
  final short = name.substring(0, name.length - last4.length).replaceFirst(RegExp(r'[^\p{L}\p{N})]+$', unicode: true), '');
  return short.isEmpty ? name : short;
}

/// The account to start on for a kind of payment: the one named after the kind, else your first of that kind.
String accountNameFor(List<PayMethod> accounts, String type) {
  final label = payTypeLabels[type] ?? type;
  return (accounts.where((a) => a.name.toLowerCase() == label.toLowerCase()).firstOrNull ?? accounts.where((a) => a.type == type).firstOrNull)?.name ?? label;
}

/// The account behind a card as Google Wallet names it, also after you renamed the account. An account you added by hand
/// is recognised by its last 4 digits, when only one card has them.
PayMethod? accountOfCard(List<PayMethod> accounts, String card) {
  final c = card.trim().toLowerCase();
  final known = accounts.where((a) => a.walletName?.toLowerCase() == c).firstOrNull ?? accounts.where((a) => a.name.toLowerCase() == c).firstOrNull;
  if (known != null) return known;
  final digits = endDigits(card);
  if (digits == null) return null;
  final same = accounts.where((a) => a.last4 == digits && a.walletName == null && (a.type == 'credit_card' || a.type == 'debit')).toList();
  return same.length == 1 ? same.single : null;
}

/// What one account comes to. [account] is null for everything paid with accounts that were deleted.
class AccountTotal {
  const AccountTotal(this.account, this.cents, this.sumCents, this.txns);
  final PayMethod? account;
  final int cents;
  final int sumCents; // over all accounts
  final List<Txn> txns; // newest first, as given
  double get share => sumCents <= 0 ? 0 : cents / sumCents;

  /// "37% of this month"
  String shareText(bool month) {
    if (cents <= 0) return month ? 'Nothing this month' : 'Nothing yet';
    final pct = (share * 100).round();
    return '${pct == 0 ? 'Under 1' : pct}% of ${month ? 'this month' : 'all spending'}';
  }
}

/// Spending per account, in your order. Every spending entry lands in exactly one place, so the cards add up to the total.
/// Amounts are your own share of a split bill, as everywhere else.
List<AccountTotal> accountTotals(List<Txn> txns, List<PayMethod> accounts, {required bool month, required String today}) {
  final range = month ? periodRange(const TxnFilter(period: 'month'), today) : null;
  final at = {for (final (i, a) in accounts.indexed) a.name.trim().toLowerCase(): i};
  final lists = [for (final _ in accounts) <Txn>[]];
  final gone = <Txn>[];
  var anyGone = false;
  for (final t in txns) {
    if (t.direction != 'spend' || t.deletedAt != null) continue;
    final i = at[paidWith(t.paymentType, t.paymentMethod).trim().toLowerCase()];
    if (i == null) anyGone = true;
    if (range != null && (t.spentAt.compareTo(range.from) < 0 || t.spentAt.compareTo(range.to) > 0)) continue;
    (i == null ? gone : lists[i]).add(t);
  }
  int sum(List<Txn> l) => l.fold(0, (a, t) => a + t.amountCents);
  final all = lists.fold(0, (a, l) => a + sum(l)) + sum(gone);
  return [
    for (final (i, a) in accounts.indexed) AccountTotal(a, sum(lists[i]), all, lists[i]),
    if (anyGone) AccountTotal(null, sum(gone), all, gone),
  ];
}
