import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/fund.dart';
import '../core/push_body.dart' show maxCents;
import '../core/time.dart';
import '../data/sweeps.dart';
import '../theme/theme.dart';

/// Add money and Take out, on the goal card and on the history page.
class FundButtons extends StatelessWidget {
  const FundButtons({super.key, required this.savedCents});
  final int savedCents;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: FilledButton(
            onPressed: () => editFund(context),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: const Text('Add money'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton(
            onPressed: savedCents <= 0 ? null : () => editFund(context, takeOut: true),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 8), foregroundColor: Brand.forest, side: const BorderSide(color: Brand.line)),
            child: const Text('Take out', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ]);
}

/// Opens the form for a new line, or for [line] to change or delete it.
Future<void> editFund(BuildContext context, {bool takeOut = false, FundLine? line}) =>
    showDialog<void>(context: context, builder: (_) => _FundDialog(takeOut: line == null ? takeOut : line.cents < 0, line: line));

class _FundDialog extends ConsumerStatefulWidget {
  const _FundDialog({required this.takeOut, this.line});
  final bool takeOut;
  final FundLine? line;
  @override
  ConsumerState<_FundDialog> createState() => _FundDialogState();
}

class _FundDialogState extends ConsumerState<_FundDialog> {
  late final _amount = TextEditingController(text: widget.line == null ? '' : (widget.line!.cents.abs() / 100).toStringAsFixed(2));
  late final _note = TextEditingController(text: widget.line?.note ?? '');
  late String _date = widget.line?.date ?? todayKL();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() change) async {
    if (_busy) return;
    _busy = true;
    String? why;
    try {
      why = await change();
    } catch (_) {
      why = 'Could not save. Try again.';
    }
    _busy = false;
    if (!mounted) return;
    why == null ? Navigator.of(context).pop() : setState(() => _error = why);
  }

  void _save() {
    final cents = parseCents(_amount.text);
    if (cents == null || cents <= 0) return setState(() => _error = 'Enter an amount above zero, like 50 or 12.50.');
    if (cents > maxCents) return setState(() => _error = 'That amount is too large.');
    _run(() => saveFundLine(ref, key: widget.line?.key, cents: widget.takeOut ? -cents : cents, date: _date, note: _note.text));
  }

  Future<void> _pickDate() async {
    final now = parseYmd(todayKL());
    final at = parseYmd(_date);
    final picked = await showDatePicker(context: context, initialDate: at.isAfter(now) ? now : at, firstDate: DateTime.utc(now.year - 5), lastDate: now);
    if (picked != null && mounted) setState(() => _date = ymd(picked));
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    final sweep = line?.isSweep ?? false;
    return AlertDialog(
      title: Text(sweep ? 'Weekly sweep' : widget.takeOut ? 'Take out' : 'Add money'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (line == null) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('This keeps count only. Move the real money in your bank app.', style: TextStyle(fontSize: 13, color: Brand.muted))),
          if (sweep) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Left over from the week ending ${shortDate(line!.date)}.', style: const TextStyle(fontSize: 13, color: Brand.muted))),
          TextField(
            controller: _amount,
            autofocus: line == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Amount', prefixText: 'RM ', errorText: _error, errorMaxLines: 3),
          ),
          if (!sweep) ...[
            const SizedBox(height: 10),
            TextField(controller: _note, maxLength: 80, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Note (optional)', counterText: '')),
            TextButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(_date == todayKL() ? 'Today' : shortDate(_date)),
              style: TextButton.styleFrom(foregroundColor: Brand.forest, padding: EdgeInsets.zero),
            ),
          ],
        ]),
      ),
      actions: [
        if (line != null) TextButton(onPressed: () => _run(() => deleteFundLine(ref, line)), child: const Text('Delete', style: TextStyle(color: Brand.danger))),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _save, child: const Text('Save', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
      ],
    );
  }
}

/// Bills > the savings goal > History: every add, take-out and weekly sweep. Tap one to change or delete it.
class FundPage extends ConsumerWidget {
  const FundPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(fundProvider).asData?.value;
    final goal = ref.watch(sweepProvider).asData?.value;
    final total = fundTotal(lines ?? const []);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        title: Text(goal?.goalName ?? 'Savings goal', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          Text(rm(total), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -1, color: Brand.forest)),
          if (goal != null && goal.hasGoal) Text('of ${rm(goal.goalTargetCents)}', style: const TextStyle(fontSize: 14, color: Brand.muted)),
          const SizedBox(height: 14),
          FundButtons(savedCents: total),
          const SizedBox(height: 22),
          const Text('History', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          if (lines != null && lines.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Nothing yet. Add money here, or sweep what is left when a week ends under your cap.', style: TextStyle(fontSize: 14, color: Brand.muted, height: 1.4))),
          for (final l in lines ?? const <FundLine>[])
            InkWell(
              onTap: () => editFund(context, line: l),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.isSweep ? 'Weekly sweep' : l.note.isNotEmpty ? l.note : l.cents < 0 ? 'Taken out' : 'Added', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      Text(l.isSweep ? 'Week ending ${shortDate(l.date)}' : shortDate(l.date), style: const TextStyle(fontSize: 13, color: Brand.muted)),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Text(rm(l.cents, plus: true), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: l.cents < 0 ? Brand.danger : Brand.forest)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
