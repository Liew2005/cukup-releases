import 'dart:convert';

import '../data/db.dart';
import 'pay_types.dart';
import 'recurring.dart' show shiftMonth;
import 'split_bill.dart' show evenSplit;
import 'time.dart';

// Bills you fill in each month, and the statements of credit cards and pay-later accounts. Pure maths: everything here is
// worked out from entries and rows of the bills table each time, so nothing has to run on the 10th or on a statement day.
//
// A row's id says what it is:
//   bt-<type>-<YYYY-MM>       one of your own bills, for the round that starts on the 10th of that month
//   inst-<plan>-<n>           one instalment; the plan is the id of the purchase, or a new one
//   st-<account>-<YYYY-MM>    a statement by the month it closes in, stored once it is changed or paid
//   anything else             a bill from before 2.6.0
// Paying one makes the entry bill-<row id>.

const billTypePrefix = 'billtype.';
const planPrefix = 'plan.';
const statementPrefix = 'stmt.';
const billPrefixes = [billTypePrefix, planPrefix, statementPrefix];
const deletedBillValue = '{"x":1}'; // synced values are never removed (core/app_state.dart), so a deleted one stays as a mark

const _roundDay = 10;

String billEntryId(String billId) => 'bill-$billId';
bool isBillEntry(String txnId) => txnId.startsWith('bill-');

/// The purchase or plan an instalment belongs to, or null for any other row.
String? planOf(String billId) => billId.startsWith('inst-') ? billId.substring(5, billId.lastIndexOf('-')) : null;

/// Purchases on instalments. They do not count themselves: their payments do.
Set<String> plannedIds(Iterable<Bill> bills) => {for (final b in bills) ?planOf(b.id)};

/// Day [day] of [month] (YYYY-MM), or its last day when the month is shorter.
String dayIn(String month, int day) {
  final last = parseYmd(addDays(nextFirst('$month-01'), -1)).day;
  return '$month-${(day < last ? day : last).toString().padLeft(2, '0')}';
}

/// The month whose 10th started the round [date] is in.
String roundOf(String date) => parseYmd(date).day >= _roundDay ? date.substring(0, 7) : shiftMonth(date.substring(0, 7), -1);

/// When an account's statement closes and is due. [from]: the month the first one Cukup keeps closes in.
class StatementDates {
  const StatementDates({required this.day, required this.due, this.from = ''});
  final int day;
  final int due;
  final String from;

  String encode() => jsonEncode({'s': day, 'd': due, 'f': from});

  static StatementDates? decode(String? value) {
    final m = _map(value);
    final day = m?['s'], due = m?['d'], from = m?['f'];
    if (day is! int || due is! int || from is! String || day < 1 || day > 31 || due < 1 || due > 31 || !RegExp(r'^\d{4}-\d{2}$').hasMatch(from)) return null;
    return StatementDates(day: day, due: due, from: from);
  }

  /// A purchase on the statement day still goes on that statement.
  String closeMonthOf(String date) {
    final month = date.substring(0, 7);
    return date.compareTo(closes(month)) <= 0 ? month : shiftMonth(month, 1);
  }

  int get _dueShift => due > day ? 0 : 1;
  String closes(String closeMonth) => dayIn(closeMonth, day);
  String opens(String closeMonth) => addDays(closes(shiftMonth(closeMonth, -1)), 1);
  String dueDate(String closeMonth) => dayIn(shiftMonth(closeMonth, _dueShift), due);
  String closeMonthOfDue(String dueDate) => shiftMonth(dueDate.substring(0, 7), -_dueShift);
}

Map<String, dynamic>? _map(String? value) {
  try {
    final m = jsonDecode(value ?? '');
    return m is Map<String, dynamic> && m['x'] == null ? m : null;
  } catch (_) {
    return null;
  }
}

class BillType {
  const BillType(this.id, this.name);
  final String id;
  final String name;
  String encode() => jsonEncode({'n': name});
}

/// One round of a card or pay-later account.
class Statement {
  const Statement({required this.account, required this.dates, required this.month, required this.purchases, required this.instalments, required this.stored, required this.open});
  final PayMethod account;
  final StatementDates dates;
  final String month; // it closes in
  final List<Txn> purchases; // counted when they were bought
  final List<Bill> instalments;
  final Bill? stored; // set once the total was changed, or it was paid
  final bool open; // still building up

  String get id => 'st-${account.id}-$month';
  String get closes => dates.closes(month);
  String get dueDate => dates.dueDate(month);

  /// What the account was charged for purchases, friends' shares included.
  int get purchaseCents => purchases.fold(0, (s, t) => s + chargedCents(t));
  int get totalCents => stored?.amountCents ?? purchaseCents + instalments.fold(0, (s, b) => s + b.amountCents);

  /// The part of a payment that is new spending: instalments, fees and interest. The purchases already counted.
  int newSpending(int paidCents) => paidCents > purchaseCents ? paidCents - purchaseCents : 0;

  /// The row to store for it.
  Bill row(int cents) => stored?.copyWith(amountCents: cents, dueDate: dueDate) ?? Bill(id: id, name: '${account.name} statement', kind: account.type == 'credit_card' ? 'credit_card' : 'spaylater', dueDate: dueDate, amountCents: cents);
}

int chargedCents(Txn t) => (t.receiptTotalCents ?? 0) > t.amountCents ? t.receiptTotalCents! : t.amountCents;

class AccountBills {
  const AccountBills({required this.account, required this.dates, required this.statements, required this.later});
  final PayMethod account;
  final StatementDates dates;
  final List<Statement> statements; // unpaid, oldest first; the last one is still building up
  final List<Bill> later; // instalments on statements after that
}

/// Something with a due date, for the reminders. [cents] is null while a statement is still building up.
typedef Due = ({String id, String name, String dueDate, int? cents});

/// Everything the Bills screen and the reminders show, worked out from what is stored.
class BillBook {
  BillBook._(this.round, this.types, this.accounts, this.unpaid, this.paid, this._plans, this._dates, this._bills, this._old);
  final String round;
  final List<BillType> types;
  final List<AccountBills> accounts; // those with statement dates
  final List<Bill> unpaid; // on no statement
  final List<Bill> paid; // newest first
  final Map<String, Statement> paidStatements = {}; // by id, to see and change what was paid
  final Map<String, int> _plans; // plan -> account
  final Map<int, StatementDates> _dates;
  final List<Bill> _bills;
  final int? _old;

  factory BillBook({required List<Txn> txns, required List<Bill> bills, required List<PayMethod> accounts, required Map<String, String> kv, required String today}) {
    final types = <BillType>[], plans = <String, int>{}, dates = <int, StatementDates>{};
    for (final e in kv.entries) {
      if (e.key.startsWith(billTypePrefix)) {
        final name = _map(e.value)?['n'];
        if (name is String) types.add(BillType(e.key.substring(billTypePrefix.length), name));
      } else if (e.key.startsWith(planPrefix)) {
        final account = _map(e.value)?['a'];
        if (account is int) plans[e.key.substring(planPrefix.length)] = account;
      } else if (e.key.startsWith(statementPrefix)) {
        final id = int.tryParse(e.key.substring(statementPrefix.length));
        final d = StatementDates.decode(e.value);
        if (id != null && d != null && accounts.any((a) => a.id == id && hasStatements(a.type))) dates[id] = d;
      }
    }
    types.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    // SPayLater bills from before 2.6.0 were each a month's instalments added up.
    final later = accounts.where((a) => a.type == 'spaylater').toList();
    final old = (later.where((a) => a.name.trim().toLowerCase() == 'spaylater').firstOrNull ?? later.firstOrNull)?.id;
    final book = BillBook._(roundOf(today), types, [], [], [], plans, dates, bills, old);

    final byId = {for (final b in bills) b.id: b};
    final planned = plannedIds(bills);
    final shown = <String>{};
    for (final a in accounts) {
      final d = dates[a.id];
      if (d == null) continue;
      final rows = [for (final b in bills) if (book.accountOf(b) == a.id) b];
      final mine = [for (final t in txns) if (t.direction == 'spend' && t.deletedAt == null && !planned.contains(t.id) && paidWith(t.paymentType, t.paymentMethod).trim().toLowerCase() == a.name.trim().toLowerCase()) t];
      final now = d.closeMonthOf(today);
      final statements = <Statement>[];
      for (var m = d.from; m.compareTo(now) <= 0; m = shiftMonth(m, 1)) {
        final s = Statement(
          account: a,
          dates: d,
          month: m,
          purchases: [for (final t in mine) if (d.closeMonthOf(t.spentAt) == m) t],
          instalments: [for (final b in rows) if (d.closeMonthOfDue(b.dueDate) == m) b],
          stored: byId['st-${a.id}-$m'],
          open: m == now,
        );
        if (s.stored?.paidAt != null) {
          book.paidStatements[s.id] = s;
          continue;
        }
        shown.add(s.id);
        if (s.open || s.totalCents > 0) statements.add(s);
      }
      final coming = [for (final b in rows) if (d.closeMonthOfDue(b.dueDate).compareTo(now) > 0) b]..sort((a, b) => a.dueDate.compareTo(b.dueDate));
      book.accounts.add(AccountBills(account: a, dates: d, statements: statements, later: coming));
    }

    for (final b in bills) {
      if (shown.contains(b.id) || book.accountOf(b) != null) continue;
      (b.paidAt == null ? book.unpaid : book.paid).add(b);
    }
    book.unpaid.sort((a, b) => a.dueDate.compareTo(b.dueDate));
    book.paid.sort((a, b) => b.paidAt!.compareTo(a.paidAt!));
    return book;
  }

  /// The account whose statements carry this row, or null when it stands on its own.
  int? accountOf(Bill b) {
    if (b.paidAt != null || b.id.startsWith('st-') || b.id.startsWith('bt-')) return null;
    final plan = planOf(b.id);
    final account = plan != null ? _plans[plan] : (b.kind == 'spaylater' ? _old : null);
    final d = _dates[account];
    return d == null || d.closeMonthOfDue(b.dueDate).compareTo(d.from) < 0 ? null : account;
  }

  /// The day a row on a statement was paid: the day its statement was. Null when it is still to pay.
  String? paidOn(Bill b) {
    if (b.paidAt != null) return b.paidAt;
    final account = accountOf(b);
    if (account == null) return null;
    final id = 'st-$account-${_dates[account]!.closeMonthOfDue(b.dueDate)}';
    return _bills.where((x) => x.id == id).firstOrNull?.paidAt;
  }

  bool statementPaid(int account, String month) => _bills.any((b) => b.id == 'st-$account-$month' && b.paidAt != null);
  StatementDates? datesOf(int account) => _dates[account];
  Iterable<Bill> rowsOn(int account) => _bills.where((b) => accountOf(b) == account);
  Iterable<String> plansOn(int account) => [for (final e in _plans.entries) if (e.value == account) e.key];
  Iterable<Bill> rowsOfPlan(String plan) => _bills.where((b) => planOf(b.id) == plan);
  Bill? byId(String id) => _bills.where((b) => b.id == id).firstOrNull;

  /// This round's row of one of your bills; null until its amount is entered.
  Bill? thisRound(BillType t) => byId('bt-${t.id}-$round');

  /// When this round's bill is probably due: a month after the last one, else the last day of the round.
  String usualDue(BillType t) {
    final before = _bills.where((b) => b.id.startsWith('bt-${t.id}-') && b.id.compareTo('bt-${t.id}-$round') < 0).toList()..sort((a, b) => a.id.compareTo(b.id));
    if (before.isEmpty) return '${shiftMonth(round, 1)}-09';
    final last = before.last;
    final ago = _months(last.id.substring(last.id.length - 7), round);
    return dayIn(shiftMonth(last.dueDate.substring(0, 7), ago), parseYmd(last.dueDate).day);
  }

  /// Closed statements and bills with an amount.
  int get toPayCents => unpaid.fold<int>(0, (s, b) => s + b.amountCents) + accounts.expand((a) => a.statements).where((s) => !s.open).fold<int>(0, (s, x) => s + x.totalCents);

  List<Due> get due => [
        for (final b in unpaid) (id: b.id, name: b.name, dueDate: b.dueDate, cents: b.amountCents),
        for (final s in accounts.expand((a) => a.statements))
          if (s.totalCents > 0) (id: s.id, name: '${s.account.name} statement', dueDate: s.dueDate, cents: s.open ? null : s.totalCents),
      ];
}

int _months(String from, String to) => (int.parse(to.substring(0, 4)) - int.parse(from.substring(0, 4))) * 12 + int.parse(to.substring(5, 7)) - int.parse(from.substring(5, 7));

bool hasStatements(String type) => type == 'credit_card' || type == 'spaylater';

/// One row per payment after the first [paid], on the statement that closes in [firstMonth] and the ones after it. All
/// [count] payments add up to [totalCents] exactly.
List<Bill> planRows({required String plan, required String name, required PayMethod account, required StatementDates dates, required int totalCents, required int count, required String firstMonth, int paid = 0}) => [
      for (final (i, cents) in evenSplit(totalCents, count).indexed.skip(paid))
        Bill(id: 'inst-$plan-${i + 1}', name: '$name ${i + 1}/$count', kind: account.type == 'credit_card' ? 'credit_card' : 'spaylater', dueDate: dates.dueDate(shiftMonth(firstMonth, i - paid)), amountCents: cents),
    ];
