import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/accounts.dart';
import '../core/bills.dart';
import '../core/pay_types.dart';
import '../data/bill_pay.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'account_card.dart';
import 'bill_forms.dart' show StatementDayFields;
import 'chips.dart';
import 'once.dart';
import 'payment_picker.dart';

/// The stored kind keeps its first name, because older entries are matched by it (core/pay_types.dart).
final _typeLabels = {...payTypeLabels, 'spaylater': 'Pay later'};

/// Keeps at most 4 digits. A whole card number that gets pasted is cut to its last 4 on the spot.
class Last4Formatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue next) {
    var d = next.text.replaceAll(RegExp(r'\D'), '');
    if (d.length > 4) d = d.length == old.text.length + 1 ? old.text : d.substring(d.length - 4);
    return d == next.text ? next : TextEditingValue(text: d, selection: TextSelection.collapsed(offset: d.length));
  }
}

/// New or edit account, with the card on top changing as you type. Closes with the account as saved, or null.
class AccountEditPage extends ConsumerStatefulWidget {
  const AccountEditPage({super.key, this.account});
  final PayMethod? account;

  @override
  ConsumerState<AccountEditPage> createState() => _AccountEditPageState();
}

class _AccountEditPageState extends ConsumerState<AccountEditPage> with Once {
  late final _name = TextEditingController(text: widget.account?.name ?? '');
  late final _bank = TextEditingController(text: widget.account?.bank ?? '');
  late final _last4 = TextEditingController(text: widget.account?.last4 ?? '');
  late final _dates = widget.account == null ? null : ref.read(billBookProvider).datesOf(widget.account!.id);
  late final _day = TextEditingController(text: _dates == null ? '' : '${_dates.day}');
  late final _due = TextEditingController(text: _dates == null ? '' : '${_dates.due}');
  late String _type = widget.account?.type ?? 'credit_card';
  late String _color;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final used = {for (final a in ref.read(accountsProvider)) colorKeyOf(a)};
    _color = widget.account == null ? accountColors.keys.firstWhere((k) => !used.contains(k), orElse: () => 'forest') : colorKeyOf(widget.account!);
  }

  @override
  void dispose() {
    _name.dispose();
    _bank.dispose();
    _last4.dispose();
    _day.dispose();
    _due.dispose();
    super.dispose();
  }

  Future<void> _save() => once(() async {
        final name = _name.text.trim();
        final cash = _type == 'cash';
        if (name.isEmpty) return setState(() => _error = 'Give the account a name.');
        if (!cash && _last4.text.isNotEmpty && _last4.text.length < 4) return setState(() => _error = 'Enter all 4 digits, or leave them empty.');
        final days = StatementDayFields.read(_day, _due);
        if (hasStatements(_type) && days.error != null) return setState(() => _error = days.error);
        setState(() {
          _saving = true;
          _error = null;
        });
        final a = widget.account;
        final bank = _bank.text.trim();
        final body = {'name': name, 'type': _type, 'color': _color, 'bank': cash || bank.isEmpty ? null : bank, 'last4': cash || _last4.text.isEmpty ? null : _last4.text};
        final saved = await runMethodChange(context, ref, (api) => a == null ? api.addPaymentMethod(body) : changeAccount(api, ref.read(dbProvider), a, body), done: a == null ? 'Added $name' : null);
        if (!mounted) return;
        if (!saved) return setState(() => _saving = false);
        final db = ref.read(dbProvider);
        final id = a?.id ?? (await db.getPaymentMethods()).where((m) => m.name.toLowerCase() == name.toLowerCase()).firstOrNull?.id;
        if (id != null) {
          await (hasStatements(_type) && days.day != null ? saveStatementDates(db, id, day: days.day!, due: days.due!) : clearStatementDates(db, id));
          ref.read(syncProvider.notifier).run();
        }
        if (!mounted) return;
        Navigator.of(context).pop(PayMethod(id: a?.id ?? 0, name: name, type: _type, sortOrder: a?.sortOrder ?? 0));
      }, failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _delete() async {
    if (await deletePaymentMethod(context, ref, widget.account!) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final cash = _type == 'cash';
    final name = _name.text.trim();
    final digits = cash ? '' : _last4.text;
    final more = ref.watch(accountsProvider).length > 1;
    void changed(String _) => setState(() => _error = null);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => Navigator.of(context).pop()),
        title: Text(a == null ? 'New account' : 'Edit account', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          SizedBox(
            height: 150,
            child: AccountCard(name: name.isEmpty ? 'Account name' : shownName(name, digits), color: Color(accountColors[_color]!), type: _typeLabels[_type]!, last4: digits, caption: cash ? '' : _bank.text.trim()),
          ),
          const SizedBox(height: 20),
          TextField(controller: _name, maxLength: 40, textCapitalization: TextCapitalization.words, onChanged: changed, decoration: const InputDecoration(labelText: 'Name', hintText: 'AmBank Visa, Maybank debit, TNG', counterText: '')),
          if (a != null && name.isNotEmpty && name != a.name)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Entries already paid with it get the new name too.', style: TextStyle(fontSize: 13, color: Brand.muted))),
          if (!cash) ...[
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _bank, maxLength: 30, textCapitalization: TextCapitalization.words, onChanged: changed, decoration: const InputDecoration(labelText: 'Bank (optional)', counterText: ''))),
              const SizedBox(width: 12),
              SizedBox(width: 140, child: TextField(controller: _last4, keyboardType: TextInputType.number, inputFormatters: [Last4Formatter()], onChanged: changed, decoration: const InputDecoration(labelText: 'Last 4 digits'))),
            ]),
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Optional. Cukup never keeps the full card number.', style: TextStyle(fontSize: 13, color: Brand.muted))),
          ],
          const SizedBox(height: 18),
          const FieldLabel('Type'),
          PickChips<String>(options: _typeLabels, selected: _type, onSelected: (v) => setState(() => _type = v)),
          if (_type == 'spaylater') const Padding(padding: EdgeInsets.only(top: 8), child: Text('For SPayLater, Atome and the like. It stays out of your weekly cap.', style: TextStyle(fontSize: 13, color: Brand.muted))),
          if (hasStatements(_type)) ...[
            const SizedBox(height: 14),
            StatementDayFields(day: _day, due: _due, onChanged: () => setState(() => _error = null)),
          ],
          const SizedBox(height: 18),
          const FieldLabel('Card colour'),
          Wrap(spacing: 2, children: [
            for (final c in accountColors.entries)
              Semantics(
                button: true,
                selected: _color == c.key,
                label: c.key,
                child: InkWell(
                  onTap: () => setState(() => _color = c.key),
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 48,
                    height: 48,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: _color == c.key ? Brand.ink : Colors.transparent, width: 2)),
                    child: DecoratedBox(decoration: BoxDecoration(color: Color(c.value), shape: BoxShape.circle)),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 18),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
          FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save')),
          if (a != null && more)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(onPressed: _saving ? null : _delete, style: TextButton.styleFrom(foregroundColor: Brand.danger, minimumSize: const Size.fromHeight(48)), child: const Text('Delete account', style: TextStyle(fontWeight: FontWeight.w700))),
            ),
        ]),
      ),
    );
  }
}
