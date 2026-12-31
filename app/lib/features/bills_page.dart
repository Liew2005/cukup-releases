import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bills.dart';
import '../core/format.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../data/today.dart';
import '../theme/theme.dart';
import 'bill_forms.dart';
import 'payment_picker.dart' show editPaymentMethod;

/// Your own bills for this round, and the statements of cards and pay-later accounts (see core/bills.dart).
class BillsPage extends ConsumerWidget {
  const BillsPage({super.key});

  Future<void> _add(BuildContext context) async {
    final what = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(leading: const Icon(Icons.receipt_long_outlined), title: const Text('Bill'), subtitle: const Text('Comes back every month: rent, internet, gym'), onTap: () => Navigator.pop(s, 'bill')),
          ListTile(leading: const Icon(Icons.credit_card), title: const Text('Instalment'), subtitle: const Text('Something you are paying off on a card or pay later'), onTap: () => Navigator.pop(s, 'plan')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (what == null || !context.mounted) return;
    await (what == 'bill' ? showBillForm(context) : showPlanForm(context));
  }

  static String _dueText(String today, String due) {
    final days = daysBetween(today, due);
    if (days < 0) return 'Overdue by ${-days} ${days == -1 ? 'day' : 'days'}';
    if (days == 0) return 'Due today';
    if (days == 1) return 'Due tomorrow';
    return 'Due ${shortDate(due)}';
  }

  static Color _dueColor(String today, String due) {
    final days = daysBetween(today, due);
    return days < 0 ? Brand.danger : (days <= 3 ? const Color(0xFF9A6A00) : Brand.muted);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(billBookProvider);
    final today = ref.watch(todayProvider);
    final overdue = [for (final b in book.unpaid) if (b.dueDate.compareTo(today) < 0) b];
    final rounds = {for (final t in book.types) t.id: book.thisRound(t)};
    final inRound = {for (final b in rounds.values) ?b?.id};
    final others = [for (final b in book.unpaid) if (!overdue.contains(b) && !inRound.contains(b.id)) b];
    final paid = [for (final b in book.paid) if (!inRound.contains(b.id)) b];
    final undated = [for (final a in ref.watch(accountsProvider)) if (a.id > 0 && hasStatements(a.type) && book.datesOf(a.id) == null) a];

    Widget unpaidRow(Bill b, {BillType? type}) => _Row(
          title: b.name,
          sub: _dueText(today, b.dueDate),
          subColor: _dueColor(today, b.dueDate),
          cents: b.amountCents,
          onTap: () => showBillForm(context, type: type, bill: b),
          action: _pill('Mark paid', () => showPayForm(context, ref, b)),
        );

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('Bills', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
            TextButton.icon(onPressed: () => _add(context), icon: const Icon(Icons.add, size: 18), label: const Text('Add'), style: TextButton.styleFrom(foregroundColor: Brand.forest)),
          ]),
          Text(book.toPayCents > 0 ? '${rm(book.toPayCents)} to pay' : 'Nothing to pay right now', style: const TextStyle(fontSize: 15, color: Brand.muted)),
          if (overdue.isNotEmpty) const _Heading('Overdue'),
          for (final b in overdue) unpaidRow(b, type: book.types.where((t) => rounds[t.id]?.id == b.id).firstOrNull),
          if (book.accounts.isNotEmpty || undated.isNotEmpty) const _Heading('Cards and pay later'),
          for (final a in book.accounts) _AccountCard(bills: a, today: today),
          for (final a in undated)
            _Row(title: a.name, sub: 'Add its statement day to see its bill', subColor: Brand.muted, onTap: () => editPaymentMethod(context, ref, method: a), action: _pill('Set dates', () => editPaymentMethod(context, ref, method: a))),
          _Heading('My bills', note: '${shortDate('${book.round}-10')} to ${shortDate(addDays(dayIn(nextFirst('${book.round}-10').substring(0, 7), 10), -1))}'),
          if (book.types.isEmpty && others.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('Add the bills you pay every month. Each goes back to RM 0 on the 10th, for you to enter the new amount.', style: TextStyle(color: Brand.muted))),
          for (final t in book.types)
            if (rounds[t.id] == null)
              _Row(title: t.name, sub: 'No amount yet', subColor: Brand.muted, cents: 0, dim: true, onTap: () => showBillForm(context, type: t), action: _pill('Enter amount', () => showBillForm(context, type: t)))
            else if (rounds[t.id]!.paidAt != null)
              _paidRow(context, ref, book, rounds[t.id]!)
            else if (!overdue.contains(rounds[t.id]))
              unpaidRow(rounds[t.id]!, type: t),
          for (final b in others) unpaidRow(b),
          if (paid.isNotEmpty) const _Heading('Paid'),
          for (final b in paid.take(12)) _paidRow(context, ref, book, b),
        ],
      ),
    );
  }

  Widget _paidRow(BuildContext context, WidgetRef ref, BillBook book, Bill b) => _Row(
        title: b.name,
        sub: 'Paid ${shortDate(b.paidAt!.substring(0, 10))}',
        subColor: Brand.muted,
        cents: b.amountCents,
        dim: true,
        onTap: () => showPayForm(context, ref, b, statement: book.paidStatements[b.id]),
        action: const Icon(Icons.check_circle, color: Brand.forest, size: 22),
      );
}

Widget _pill(String text, VoidCallback onTap) => FilledButton.tonal(
      onPressed: onTap,
      style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 14), backgroundColor: Brand.mint, foregroundColor: Brand.forest),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
    );

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.note});
  final String text;
  final String? note;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          if (note != null) Text(note!, style: const TextStyle(fontSize: 13, color: Brand.muted)),
        ]),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, required this.sub, required this.subColor, required this.onTap, required this.action, this.cents, this.dim = false});
  final String title;
  final String sub;
  final Color subColor;
  final int? cents;
  final VoidCallback onTap;
  final Widget action;
  final bool dim;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: dim ? Brand.muted : Brand.ink)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 13, color: subColor, fontWeight: FontWeight.w600)),
              ]),
            ),
            if (cents != null) Text(rm(cents!), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: dim ? Brand.muted : Brand.ink)),
            const SizedBox(width: 10),
            action,
          ]),
        ),
      );
}

/// One card or pay-later account: what is to pay, what is building up, and the instalments after that.
class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.bills, required this.today});
  final AccountBills bills;
  final String today;

  Widget _line(String left, int cents, {VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(child: Text(left, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14))),
            const SizedBox(width: 10),
            Text(rm(cents), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ]),
        ),
      );

  Widget _statement(BuildContext context, WidgetRef ref, Statement s) => Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey(s.id),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(rm(s.totalCents), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.6, color: s.open ? Brand.ink : Brand.forest)),
          subtitle: Text(
            s.open ? 'Building up, closes ${shortDate(s.closes)}. Due ${shortDate(s.dueDate)}' : 'To pay. ${BillsPage._dueText(today, s.dueDate)}',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: s.open ? Brand.muted : BillsPage._dueColor(today, s.dueDate)),
          ),
          children: [
            if (s.purchases.isEmpty && s.instalments.isEmpty) const Text('Nothing on it yet.', style: TextStyle(fontSize: 14, color: Brand.muted)),
            for (final b in s.instalments) _line(b.name, b.amountCents, onTap: () => showBillForm(context, bill: b)),
            for (final t in s.purchases) _line('${shortDate(t.spentAt)}  ${t.merchant}', chargedCents(t)),
            if (s.stored != null) const Text('You changed this total.', style: TextStyle(fontSize: 13, color: Brand.muted)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 0,
        color: Brand.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Brand.line)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(bills.account.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          for (final s in bills.statements) ...[
            _statement(context, ref, s),
            if (!s.open) Padding(padding: const EdgeInsets.only(bottom: 10), child: _pill('Mark paid', () => showPayForm(context, ref, s.row(s.totalCents), statement: s))),
          ],
          if (bills.later.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: PageStorageKey('later-${bills.account.id}'),
                tilePadding: EdgeInsets.zero,
                title: Text('${bills.later.length} ${bills.later.length == 1 ? 'payment' : 'payments'} after that, ${rm(bills.later.fold(0, (s, b) => s + b.amountCents))}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Brand.muted)),
                children: [for (final b in bills.later) _line('${shortDate(b.dueDate)}  ${b.name}', b.amountCents, onTap: () => showBillForm(context, bill: b))],
              ),
            ),
        ]),
        ),
      );
}
