import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bills.dart';
import '../core/format.dart';
import '../core/push_body.dart' show maxCents;
import '../core/recurring.dart' show shiftMonth;
import '../core/split_bill.dart' show evenSplit;
import '../core/time.dart';
import '../data/bill_pay.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'chips.dart';
import 'dup_dialog.dart';
import 'once.dart';
import 'payment_picker.dart';

Future<void> _sheet(BuildContext context, Widget form) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Brand.paper,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(c).viewInsets.bottom + 20),
        child: SingleChildScrollView(child: form),
      ),
    );

/// A new bill of your own ([type] and [bill] null), this round's amount of one, or any other unpaid bill.
Future<void> showBillForm(BuildContext context, {BillType? type, Bill? bill}) => _sheet(context, _BillForm(type: type, bill: bill));

/// Marks a bill or a closed statement paid, or changes a payment that was made.
Future<void> showPayForm(BuildContext context, WidgetRef ref, Bill bill, {Statement? statement}) async {
  final entry = bill.paidAt == null ? null : await ref.read(dbProvider).getTxn(billEntryId(bill.id));
  if (context.mounted) await _sheet(context, _PayForm(bill: bill, statement: statement, paidWith: entry?.paymentMethod));
}

/// Instalments for a [purchase] you logged, or for something bought before.
Future<void> showPlanForm(BuildContext context, {Txn? purchase, PayMethod? account}) => _sheet(context, _PlanForm(purchase: purchase, account: account));

/// The account bills are most likely paid from.
PayMethod? _usualSource(List<PayMethod> accounts) => accounts.where((a) => a.type == 'debit').firstOrNull ?? accounts.where((a) => !hasStatements(a.type)).firstOrNull;

String _money(int cents) => (cents / 100).toStringAsFixed(2);

Widget _title(String text) => Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)));
Widget _errorText(String? error) => error == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 12), child: Text(error, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600)));
Widget _hint(String text) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(text, style: const TextStyle(fontSize: 13, color: Brand.muted)));
Widget _textButton(String text, VoidCallback? onTap, {Color color = Brand.danger}) =>
    Center(child: TextButton(onPressed: onTap, child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: color, fontWeight: FontWeight.w600))));

class _AmountField extends StatelessWidget {
  const _AmountField(this.controller, {required this.label, this.onChanged});
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, prefixText: 'RM '),
      );
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.date, required this.last, required this.onPicked});
  final String label;
  final String date;
  final DateTime last;
  final ValueChanged<String> onPicked;

  Future<void> _pick(BuildContext context) async {
    final now = parseYmd(todayKL());
    final at = parseYmd(date);
    final first = DateTime.utc(now.year - 2);
    final picked = await showDatePicker(
      context: context,
      initialDate: at.isAfter(last) ? last : (at.isBefore(first) ? first : at),
      firstDate: first,
      lastDate: last,
      builder: (context, child) => Theme(data: Theme.of(context).copyWith(colorScheme: Theme.of(context).colorScheme.copyWith(primary: Brand.forest)), child: child!),
    );
    if (picked != null) onPicked(ymd(picked));
  }

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => _pick(context),
        borderRadius: BorderRadius.circular(14),
        child: InputDecorator(decoration: InputDecoration(labelText: label, suffixIcon: const Icon(Icons.calendar_today_outlined, size: 20)), child: Text(shortDate(date), style: const TextStyle(fontSize: 16))),
      );
}

/// The two days of the month a card or pay-later account runs on.
class StatementDayFields extends StatelessWidget {
  const StatementDayFields({super.key, required this.day, required this.due, required this.onChanged});
  final TextEditingController day;
  final TextEditingController due;
  final VoidCallback onChanged;

  /// Null when both are empty. [error] says what is wrong with them.
  static ({int? day, int? due, String? error}) read(TextEditingController day, TextEditingController due) {
    if (day.text.isEmpty && due.text.isEmpty) return (day: null, due: null, error: null);
    final s = int.tryParse(day.text), d = int.tryParse(due.text);
    final ok = s != null && d != null && s >= 1 && s <= 31 && d >= 1 && d <= 31;
    return ok ? (day: s, due: d, error: null) : (day: null, due: null, error: 'Enter both days, from 1 to 31.');
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label) => Expanded(
          child: TextField(controller: c, keyboardType: TextInputType.number, maxLength: 2, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => onChanged(), decoration: InputDecoration(labelText: label, counterText: '')),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [field(day, 'Statement day'), const SizedBox(width: 12), field(due, 'Due day')]),
      _hint('Days of the month. What you buy after the statement day goes on the next statement.'),
    ]);
  }
}

class _BillForm extends ConsumerStatefulWidget {
  const _BillForm({this.type, this.bill});
  final BillType? type;
  final Bill? bill;
  @override
  ConsumerState<_BillForm> createState() => _BillFormState();
}

class _BillFormState extends ConsumerState<_BillForm> with Once {
  late final _name = TextEditingController(text: widget.type?.name ?? widget.bill?.name ?? '');
  late final _amount = TextEditingController(text: widget.bill == null ? '' : _money(widget.bill!.amountCents));
  late final String _round = ref.read(billBookProvider).round;
  late String _due = widget.bill?.dueDate ?? (widget.type == null ? '${shiftMonth(_round, 1)}-09' : ref.read(billBookProvider).usualDue(widget.type!));
  bool _saving = false;
  String? _error;

  bool get _mine => widget.type != null || widget.bill == null; // one that comes back each round
  String? get _plan => widget.bill == null ? null : planOf(widget.bill!.id);

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(AppDatabase db) work) => once(() async {
        setState(() => _saving = true); // stays on while the sheet closes, so a quick second tap cannot add it twice
        await work(ref.read(dbProvider));
        ref.read(syncProvider.notifier).run();
        if (mounted) Navigator.of(context).pop();
      }, failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _save() async {
    final name = _name.text.trim();
    final cents = parseCents(_amount.text);
    if (name.isEmpty) return setState(() => _error = 'Give the bill a name.');
    if (!(_mine && _amount.text.trim().isEmpty)) {
      if (cents == null || cents <= 0) return setState(() => _error = 'Enter the amount, like 120.50.');
      if (cents > maxCents) return setState(() => _error = 'That amount is too large.');
    }
    await _run((db) => db.transaction(() async {
          final old = widget.bill;
          if (!_mine) return db.saveBill(old!.copyWith(name: name, amountCents: cents!, dueDate: _due).toCompanion(false));
          final type = await saveBillType(db, name, id: widget.type?.id);
          if (cents != null) {
            await db.saveBill(Bill(id: old?.id ?? 'bt-$type-$_round', name: name, kind: 'other', dueDate: _due, amountCents: cents).toCompanion(false));
          } else if (old != null) {
            await db.deleteBill(old.id);
          }
        }));
  }

  Future<void> _delete() => _run((db) => db.transaction(() async {
        if (_plan != null) return deletePlan(db, _plan!);
        if (widget.type != null) await deleteBillType(db, widget.type!.id);
        if (widget.bill != null) await db.deleteBill(widget.bill!.id);
      }));

  @override
  Widget build(BuildContext context) {
    final isNew = widget.type == null && widget.bill == null;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(isNew ? 'Add bill' : _plan != null ? 'Edit instalment' : 'Edit bill'),
      TextField(controller: _name, maxLength: 100, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name', hintText: 'Rent, Unifi, Gym', counterText: '')),
      const SizedBox(height: 12),
      _AmountField(_amount, label: _mine ? 'Amount this time (optional)' : 'Amount'),
      if (_mine) _hint('Goes back to RM 0 on the 10th of every month. Leave it empty until the bill comes.'),
      if (_plan == null) ...[
        const SizedBox(height: 12),
        _DateField(label: 'Due date', date: _due, last: DateTime.utc(parseYmd(todayKL()).year + 5), onPicked: (d) => setState(() => _due = d)),
      ],
      _errorText(_error),
      const SizedBox(height: 18),
      FilledButton(onPressed: _saving ? null : _save, child: Text(isNew ? 'Save bill' : 'Save changes')),
      if (!isNew) _textButton(_plan != null ? 'Remove all payments still to come' : widget.type != null ? 'Remove this bill for good' : 'Delete bill', _saving ? null : _delete),
    ]);
  }
}

class _PayForm extends ConsumerStatefulWidget {
  const _PayForm({required this.bill, this.statement, this.paidWith});
  final Bill bill;
  final Statement? statement;
  final String? paidWith;
  @override
  ConsumerState<_PayForm> createState() => _PayFormState();
}

class _PayFormState extends ConsumerState<_PayForm> with Once {
  late final _amount = TextEditingController(text: _money(widget.bill.amountCents));
  late String _date = widget.bill.paidAt?.substring(0, 10) ?? todayKL();
  PayMethod? _from;
  bool _saving = false;
  String? _error;

  bool get _paid => widget.bill.paidAt != null;

  @override
  void initState() {
    super.initState();
    final accounts = ref.read(accountsProvider);
    _from = accounts.where((a) => a.name.toLowerCase() == widget.paidWith?.toLowerCase()).firstOrNull ?? _usualSource(accounts);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _run(Future<bool> Function(AppDatabase db) work) => once(() async {
        setState(() {
          _saving = true;
          _error = null;
        });
        if (!await work(ref.read(dbProvider))) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        ref.read(syncProvider.notifier).run();
        if (mounted) Navigator.of(context).pop();
      }, failed: () {
        _saving = false;
        _error = saveFailed;
      });

  /// The amount as typed, or null with the reason shown.
  int? _cents() {
    final cents = parseCents(_amount.text);
    final wrong = cents == null || cents <= 0 ? 'Enter the amount, like 120.50.' : (cents > maxCents ? 'That amount is too large.' : null);
    if (wrong == null) return cents;
    setState(() => _error = wrong);
    return null;
  }

  Future<void> _pay() async {
    final cents = _cents();
    if (cents == null) return;
    final from = _from;
    if (from == null) return setState(() => _error = 'Pick the account you paid from.');
    await _run((db) async {
      final detected = ref.read(detectedProvider.notifier);
      // The bank or wallet reports this payment as well: without asking, it would be counted twice.
      final dup = _paid ? const DupResult(DupAnswer.save) : await askDuplicate(context, ref, merchant: widget.bill.name, amountCents: cents, date: _date, forBill: true);
      if (dup.answer != DupAnswer.save && dup.answer != DupAnswer.same) return false;
      final saved = await db.transaction(() async {
        if (dup.answer == DupAnswer.same) await db.softDelete(dup.entry!.id);
        return payBill(db, widget.bill.copyWith(amountCents: cents), date: _date, from: from, countCents: widget.statement?.newSpending(cents));
      });
      if (!saved) {
        if (mounted) setState(() => _error = 'Connect once to sync your categories, then try again.');
        return false;
      }
      if (dup.waiting != null) await kept(() => detected.combine(dup.waiting!, billEntryId(widget.bill.id)));
      return true;
    });
  }

  Future<void> _keepTotal() async {
    final cents = _cents();
    if (cents == null) return;
    await _run((db) async {
      await db.saveBill(widget.bill.copyWith(amountCents: cents).toCompanion(false));
      return true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.statement;
    final cents = parseCents(_amount.text);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(widget.bill.name),
      _AmountField(_amount, label: 'Amount', onChanged: (_) => setState(() => _error = null)),
      if (s != null && cents != null) _hint('${rm(s.purchaseCents)} already counted when you bought it. Paying adds ${rm(s.newSpending(cents))} to your spending. Change the amount if the real statement says something else.'),
      const SizedBox(height: 12),
      _DateField(label: 'Paid on', date: _date, last: parseYmd(todayKL()), onPicked: (d) => setState(() => _date = d)),
      const SizedBox(height: 14),
      const FieldLabel('Paid from'),
      PaymentPicker(selected: _from?.name, onSelected: (m) => setState(() => _from = m)),
      _hint('Counts in your overall spending for that month, never in your week.'),
      _errorText(_error),
      const SizedBox(height: 18),
      FilledButton(onPressed: _saving ? null : _pay, child: Text(_paid ? 'Save changes' : 'Mark paid')),
      if (_paid)
        _textButton('Not paid after all', _saving ? null : () => _run((db) async {
              await unpayBill(db, widget.bill);
              return true;
            })),
      if (!_paid && s != null) _textButton('Only save the amount, pay later', _saving ? null : _keepTotal, color: Brand.forest),
      if (!_paid && s?.stored != null)
        _textButton('Use the total Cukup worked out', _saving ? null : () => _run((db) async {
              await db.deleteBill(s!.id);
              return true;
            }), color: Brand.muted),
    ]);
  }
}

class _PlanForm extends ConsumerStatefulWidget {
  const _PlanForm({this.purchase, this.account});
  final Txn? purchase;
  final PayMethod? account;
  @override
  ConsumerState<_PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<_PlanForm> with Once {
  late final _name = TextEditingController(text: widget.purchase?.merchant ?? '');
  late final _total = TextEditingController(text: widget.purchase == null ? '' : _money(widget.purchase!.amountCents));
  final _count = TextEditingController();
  final _paid = TextEditingController();
  final _day = TextEditingController();
  final _due = TextEditingController();
  late PayMethod? _account = widget.account;
  bool _recordLatest = false; // the last payment made is added to your spending
  String _latestDate = todayKL();
  late PayMethod? _latestFrom = _usualSource(ref.read(accountsProvider));
  String? _first; // the month the first statement closes in; null follows the usual one
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _total, _count, _paid, _day, _due]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _paidCount => int.tryParse(_paid.text) ?? 0;

  /// The account's dates, or the ones being typed for it.
  StatementDates? _dates(BillBook book) {
    final a = _account;
    if (a == null) return null;
    final kept = book.datesOf(a.id);
    if (kept != null) return kept;
    final typed = StatementDayFields.read(_day, _due);
    if (typed.day == null) return null;
    final bare = StatementDates(day: typed.day!, due: typed.due!);
    return StatementDates(day: bare.day, due: bare.due, from: bare.closeMonthOf(todayKL()));
  }

  /// The statements the first payment can go on: from the one the purchase is on, leaving out what is paid.
  List<String> _choices(BillBook book, StatementDates d) {
    final now = d.closeMonthOf(todayKL());
    var m = widget.purchase == null ? shiftMonth(now, -1) : d.closeMonthOf(widget.purchase!.spentAt);
    if (m.compareTo(shiftMonth(now, -3)) < 0) m = shiftMonth(now, -3);
    if (m.compareTo(d.from) < 0) m = d.from;
    final out = <String>[];
    for (; m.compareTo(shiftMonth(now, 2)) <= 0; m = shiftMonth(m, 1)) {
      if (!book.statementPaid(_account!.id, m)) out.add(m);
    }
    return out;
  }

  String _firstOf(List<String> choices, StatementDates d) {
    if (choices.contains(_first)) return _first!;
    final now = d.closeMonthOf(todayKL());
    return (widget.purchase == null || _paidCount > 0) && choices.contains(now) ? now : choices.first;
  }

  Future<void> _save(BillBook book) => once(() async {
        final name = _name.text.trim();
        final total = parseCents(_total.text);
        final count = int.tryParse(_count.text) ?? 0;
        String? wrong;
        if (name.isEmpty) {
          wrong = 'Say what you bought.';
        } else if (_account == null) {
          wrong = 'Pick the card or pay-later account.';
        } else if (total == null || total <= 0) {
          wrong = 'Enter the total to repay, like 300.00.';
        } else if (total > maxCents) {
          wrong = 'That amount is too large.';
        } else if (count < 1 || count > 60 || total < count) {
          wrong = 'Enter how many payments, from 1 to 60.';
        } else if (_paidCount >= count) {
          wrong = 'Already paid has to be less than all payments.';
        } else if (_paidCount > 0 && _recordLatest && _latestFrom == null) {
          wrong = 'Pick the account you paid from.';
        } else if (_dates(book) == null) {
          wrong = 'Enter the statement day and due day, from 1 to 31.';
        }
        if (wrong != null) return setState(() => _error = wrong);
        final account = _account!;
        if (account.id < 0) return needsFirstSync(context);
        final db = ref.read(dbProvider);
        final typed = _dates(book)!;
        final paid = _paidCount;
        final latest = paid > 0 && _recordLatest ? (date: _latestDate, from: _latestFrom!) : null;
        final detected = ref.read(detectedProvider.notifier);
        setState(() => _saving = true);
        var dup = const DupResult(DupAnswer.save);
        if (latest != null) {
          dup = await askDuplicate(context, ref, merchant: '$name $paid/$count', amountCents: evenSplit(total!, count)[paid - 1], date: latest.date, forBill: true);
          if (dup.answer != DupAnswer.save && dup.answer != DupAnswer.same) {
            if (mounted) setState(() => _saving = false);
            return;
          }
        }
        late final String plan;
        await db.transaction(() async {
          final dates = book.datesOf(account.id) ?? await saveStatementDates(db, account.id, day: typed.day, due: typed.due);
          if (dup.answer == DupAnswer.same) await db.softDelete(dup.entry!.id);
          plan = await savePlan(db, purchase: widget.purchase, name: name, account: account, dates: dates, totalCents: total!, count: count, firstMonth: _firstOf(_choices(book, dates), dates), paid: paid, latest: latest);
        });
        if (dup.waiting != null) await kept(() => detected.combine(dup.waiting!, billEntryId('inst-$plan-$paid')));
        ref.read(syncProvider.notifier).run();
        if (mounted) Navigator.of(context).pop();
      }, failed: () {
        _saving = false;
        _error = saveFailed;
      });

  @override
  Widget build(BuildContext context) {
    final book = ref.watch(billBookProvider);
    final accounts = [for (final a in ref.watch(accountsProvider)) if (hasStatements(a.type)) a];
    final dates = _dates(book);
    final choices = dates == null ? const <String>[] : _choices(book, dates);
    final total = parseCents(_total.text), count = int.tryParse(_count.text) ?? 0;
    final each = total != null && count >= 1 && count <= 60 && total >= count ? evenSplit(total, count) : null;
    final paid = _paidCount;
    final left = each == null || paid >= count ? null : each.sublist(paid);
    void changed(String _) => setState(() => _error = null);
    Widget number(TextEditingController c, String label) => Expanded(
          child: TextField(controller: c, keyboardType: TextInputType.number, maxLength: 2, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: changed, decoration: InputDecoration(labelText: label, counterText: '')),
        );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(widget.purchase == null ? 'Add instalment' : 'Pay in instalments'),
      TextField(controller: _name, maxLength: 80, textCapitalization: TextCapitalization.sentences, onChanged: changed, decoration: const InputDecoration(labelText: 'What you bought', counterText: '')),
      const SizedBox(height: 14),
      if (widget.purchase == null) ...[
        const FieldLabel('Paid with'),
        if (accounts.isEmpty) const Text('Add a credit card or pay-later account first, in Accounts.', style: TextStyle(color: Brand.muted)),
        PickChips<int>(options: {for (final a in accounts) a.id: a.name}, selected: _account?.id, onSelected: (id) => setState(() => _account = accounts.firstWhere((a) => a.id == id))),
      ] else
        Text('On ${_account?.name}', style: const TextStyle(fontWeight: FontWeight.w700)),
      if (_account != null && book.datesOf(_account!.id) == null) ...[
        const SizedBox(height: 14),
        StatementDayFields(day: _day, due: _due, onChanged: () => setState(() => _error = null)),
      ],
      const SizedBox(height: 14),
      _AmountField(_total, label: 'Total to repay', onChanged: changed),
      const SizedBox(height: 12),
      Row(children: [number(_count, 'Payments in all'), const SizedBox(width: 12), number(_paid, 'Already paid')]),
      _hint(left == null
          ? 'The full total, with any fee or interest, and the payments you have made so far.'
          : '${left.length} ${left.length == 1 ? 'payment' : 'payments'} ${paid > 0 ? 'left ' : ''}of ${rm(left.last)}${left.first == left.last ? '' : ' to ${rm(left.first)}'}${paid > 0 ? '. The next one is ${paid + 1}/$count.' : ''}'),
      if (left != null && paid > 0) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _recordLatest,
          onChanged: (v) => setState(() => _recordLatest = v),
          title: Text('Record payment $paid/$count, ${rm(each![paid - 1])}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          subtitle: const Text('Adds it to your spending. Leave off if you logged it already. Payments before it are not added.', style: TextStyle(fontSize: 13, color: Brand.muted)),
        ),
        if (_recordLatest) ...[
          const SizedBox(height: 8),
          _DateField(label: 'Paid on', date: _latestDate, last: parseYmd(todayKL()), onPicked: (d) => setState(() => _latestDate = d)),
          const SizedBox(height: 14),
          const FieldLabel('Paid from'),
          PaymentPicker(selected: _latestFrom?.name, onSelected: (m) => setState(() => _latestFrom = m)),
        ],
      ],
      if (widget.purchase?.receiptTotalCents != null && widget.purchase!.receiptTotalCents! > widget.purchase!.amountCents) _hint('This is your share. The statement will say more.'),
      if (dates != null && choices.isNotEmpty) ...[
        const SizedBox(height: 14),
        FieldLabel(paid > 0 ? 'Next payment due' : 'First payment due'),
        PickChips<String>(options: {for (final m in choices) m: shortDate(dates.dueDate(m))}, selected: _firstOf(choices, dates), onSelected: (m) => setState(() => _first = m)),
      ],
      _errorText(_error),
      const SizedBox(height: 18),
      FilledButton(onPressed: _saving ? null : () => _save(book), child: const Text('Save instalments')),
      if (widget.purchase != null) _hint('The purchase itself stops counting. Each payment counts when you pay the statement.'),
    ]);
  }
}
