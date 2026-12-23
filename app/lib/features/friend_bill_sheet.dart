import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/format.dart';
import '../core/ledger.dart';
import '../core/time.dart';
import '../data/ledger.dart';
import '../theme/theme.dart';
import 'once.dart';

/// A bill added by hand on a friend's page: money they owe that never went through a split
/// (parking you paid, a top-up, cash they borrowed). Pass [existing] to change or delete one.
Future<void> showFriendBillSheet(BuildContext context, WidgetRef ref, Friend friend, {Debt? existing}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Brand.paper,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _FriendBillSheet(friend: friend, existing: existing),
    );

class _FriendBillSheet extends ConsumerStatefulWidget {
  const _FriendBillSheet({required this.friend, this.existing});
  final Friend friend;
  final Debt? existing;
  @override
  ConsumerState<_FriendBillSheet> createState() => _FriendBillSheetState();
}

class _FriendBillSheetState extends ConsumerState<_FriendBillSheet> with Once {
  late final _title = TextEditingController(text: widget.existing?.title ?? '');
  late final _amount = TextEditingController(text: widget.existing == null ? '' : (widget.existing!.cents / 100).toStringAsFixed(2));
  late final _note = TextEditingController(text: widget.existing?.items.join(', ') ?? '');
  late String _date = widget.existing?.date ?? todayKL();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = parseYmd(todayKL());
    final picked = await showDatePicker(
      context: context,
      initialDate: parseYmd(_date).isAfter(now) ? now : parseYmd(_date),
      firstDate: DateTime.utc(now.year - 2),
      lastDate: now,
      builder: (context, child) => Theme(data: Theme.of(context).copyWith(colorScheme: Theme.of(context).colorScheme.copyWith(primary: Brand.forest)), child: child!),
    );
    if (picked != null) setState(() => _date = ymd(picked));
  }

  Future<void> _save() => once(_saveNow, failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _saveNow() async {
    final title = _title.text.trim();
    final cents = parseCents(_amount.text);
    if (title.isEmpty) return setState(() => _error = 'What was it for?');
    if (cents == null || cents <= 0) return setState(() => _error = 'Enter an amount above zero, like 5.00.');
    if (cents > 100000000) return setState(() => _error = 'That amount is too large.');
    setState(() {
      _saving = true;
      _error = null;
    });
    final note = _note.text.trim();
    final old = widget.existing;
    final bill = Debt(id: old?.id ?? const Uuid().v4(), friendId: widget.friend.id, date: _date, title: title, cents: cents, items: note.isEmpty ? const [] : [note]);
    final ledger = ref.read(ledgerProvider.notifier);
    if (old == null) {
      await ledger.addDebts([bill]);
    } else {
      await ledger.updateDebt(bill);
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final old = widget.existing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this bill?'),
        content: Text('${old.title} · ${rm(old.cents)} will no longer count as owed.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Delete', style: TextStyle(color: Brand.danger))),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(ledgerProvider.notifier).deleteDebt(old.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Brand.line, borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 16),
          Text(editing ? 'Edit bill' : 'Add a bill for ${widget.friend.name}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Money ${widget.friend.name} owes you that was not split in Cukup. Your own spending does not change.', style: const TextStyle(fontSize: 13, color: Brand.muted, height: 1.35)),
          const SizedBox(height: 16),
          TextField(key: const ValueKey('bill-title'), controller: _title, autofocus: !editing, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'What for', hintText: 'Parking at Pavilion')),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('bill-amount'), controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount', prefixText: 'RM ')),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(14),
            child: InputDecorator(decoration: const InputDecoration(labelText: 'Date', suffixIcon: Icon(Icons.calendar_today_outlined, size: 20)), child: Text(_date == todayKL() ? 'Today · ${shortDate(_date)}' : shortDate(_date), style: const TextStyle(fontSize: 16))),
          ),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('bill-note'), controller: _note, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'Shown in the reminder message')),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
          const SizedBox(height: 18),
          FilledButton(onPressed: _saving ? null : _save, child: Text(editing ? 'Save changes' : 'Add bill')),
          if (editing) TextButton(onPressed: _saving ? null : _delete, style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Delete bill', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }
}
