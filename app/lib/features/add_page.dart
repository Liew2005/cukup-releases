import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../core/accounts.dart' show accountNameFor;
import '../core/format.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/location.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

import 'cap_switch.dart';
import 'category_picker.dart';
import 'payment_picker.dart';
import 'chips.dart';
import 'dup_dialog.dart';
import 'once.dart';


/// Add an entry by hand, or edit an existing one without items (pass [editId]).
class AddPage extends ConsumerStatefulWidget {
  const AddPage({super.key, this.editId});
  final String? editId;
  @override
  ConsumerState<AddPage> createState() => _AddPageState();
}

class _AddPageState extends ConsumerState<AddPage> with Once {
  final _amount = TextEditingController();
  final _name = TextEditingController();
  final _note = TextEditingController();
  Txn? _existing;
  String _direction = 'spend';
  String _payment = 'ewallet';
  String? _method; // the payment method's name; null shows the type
  int? _categoryId;
  bool? _capOverride; // null follows the category: Bills stays out of the cap
  String _date = todayKL();
  String? _error;
  bool _saving = false;
  bool _loading = false;
  bool _categoryTouched = false;
  SpotGrab? _spot; // where you are, for a new entry

  /// Typing a shop you have used before picks the category you chose last time.
  Future<void> _applyRule(String merchant) async {
    if (_categoryTouched || _direction != 'spend') return;
    final id = await ref.read(dbProvider).getRule(merchant);
    if (id != null && mounted && !_categoryTouched && id != _categoryId) setState(() => _categoryId = id);
  }

  @override
  void initState() {
    super.initState();
    if (widget.editId != null) {
      _loading = true;
      _load();
    } else {
      _spot = SpotGrab(ref.read(dbProvider));
    }
  }

  Future<void> _load() async {
    final t = await ref.read(dbProvider).getTxn(widget.editId!);
    if (t != null) {
      _existing = t;
      _amount.text = (t.amountCents / 100).toStringAsFixed(2);
      _name.text = t.merchant;
      _note.text = t.note ?? '';
      _direction = t.direction;
      _payment = t.paymentType;
      _method = t.paymentMethod;
      _categoryId = t.categoryId;
      _capOverride = t.paymentType == 'spaylater' ? null : t.countsTowardCap;
      _date = t.spentAt;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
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

  Future<void> _save(List<Cat> cats) => once(() => _saveNow(cats), failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _saveNow(List<Cat> cats) async {
    final cents = parseCents(_amount.text);
    final name = _name.text.trim();
    // the same category the chips show as picked: a remembered one may have been deleted since
    final catId = cats.any((c) => c.id == _categoryId && c.kind == _direction) ? _categoryId : cats.where((c) => c.kind == _direction).firstOrNull?.id;
    String? err;
    if (cents == null || cents <= 0) {
      err = 'Enter an amount above zero, like 12.50.';
    } else if (cents > 100000000) {
      err = 'That amount is too large.';
    } else if (name.isEmpty) {
      err = _direction == 'spend' ? 'Where did you spend it?' : 'Where did it come from?';
    } else if (catId == null) {
      err = 'Categories have not loaded yet. Open Home once while online.';
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final income = _direction == 'income';
    final payment = income ? 'debit' : _payment;
    final dup = widget.editId != null ? const DupResult(DupAnswer.save) : await askDuplicate(context, ref, merchant: name, amountCents: cents!, date: _date, direction: _direction);
    if (dup.answer != DupAnswer.save) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final now = nowIso();
    final old = _existing;
    final grab = old == null && !income ? _spot : null;
    final spot = grab?.now;
    final note = _note.text.trim();
    final id = old?.id ?? const Uuid().v4();
    final db = ref.read(dbProvider);
    final sync = ref.read(syncProvider.notifier);
    await db.saveTxn(
          TxnsCompanion.insert(
            id: id,
            spentAt: _date,
            merchant: name,
            amountCents: cents!,
            categoryId: catId!,
            paymentType: payment,
            paymentMethod: Value(income ? null : (_method ?? accountNameFor(ref.read(accountsProvider), payment))),
            createdAt: old?.createdAt ?? now,
            updatedAt: now,
            receiptTotalCents: Value((old?.receiptTotalCents ?? 0) >= cents ? old?.receiptTotalCents : null), // a share cannot be more than its receipt
            taxCents: Value(old?.taxCents ?? 0),
            direction: Value(_direction),
            countsTowardCap: Value(!income && payment != 'spaylater' && (_capOverride ?? capDefault(cats.where((c) => c.id == catId).firstOrNull?.name))),
            note: Value(note.isEmpty ? null : note),
            source: Value(old?.source ?? 'manual'),
            reference: Value(old?.reference),
            confidence: Value(old?.confidence),
            lat: Value(old?.lat ?? spot?.lat),
            lng: Value(old?.lng ?? spot?.lng),
            place: Value(old?.place),
          ),
          const [],
        );
    if (!income) await db.learnRule(name, catId);
    if (dup.waiting != null) await ref.read(detectedProvider.notifier).combine(dup.waiting!, id);
    sync.run();
    if (spot == null) grab?.addLater(db, id, sync.run); // Save does not wait for the location
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(categoriesProvider).asData?.value ?? const <Cat>[];
    final kindCats = {for (final c in cats.where((c) => c.kind == _direction)) c.id: c.name}; // for the cap switch's default
    final selected = _categoryId != null && kindCats.containsKey(_categoryId) ? _categoryId : kindCats.keys.firstOrNull;
    final editing = widget.editId != null;

    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator(color: Brand.forest)));

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => context.pop()),
        title: Text(editing ? 'Edit entry' : 'Add entry', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'spend', label: Text('Spent')), ButtonSegment(value: 'income', label: Text('Income'))],
              selected: {_direction},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() {
                _direction = s.first;
                _categoryId = null;
              }),
              style: SegmentedButton.styleFrom(selectedBackgroundColor: Brand.forest, selectedForegroundColor: Brand.paper, minimumSize: const Size.fromHeight(44)),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _amount,
              autofocus: !editing,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(labelText: 'Amount', prefixText: 'RM '),
            ),
            const SizedBox(height: 14),
            TextField(controller: _name, onChanged: _applyRule, textCapitalization: TextCapitalization.words, decoration: InputDecoration(labelText: _direction == 'spend' ? 'Where' : 'From')),
            const SizedBox(height: 10),
            DescriptionField(controller: _note),
            const SizedBox(height: 16),
            const FieldLabel('Category'),
            CategoryPicker(kind: _direction, selected: selected, onSelected: (id) => setState(() {
              _categoryId = id;
              _categoryTouched = true;
            })),
            if (_direction == 'spend') ...[
              const SizedBox(height: 18),
              const FieldLabel('Paid with'),
              PaymentPicker(selected: _method ?? accountNameFor(ref.watch(accountsProvider), _payment), onSelected: (m) => setState(() {
                _payment = m.type;
                _method = m.name;
              })),
              if (_payment == 'spaylater')
                const Padding(padding: EdgeInsets.only(top: 8), child: Text('Stays out of your weekly cap. You pay it back through the SPayLater schedule.', style: TextStyle(fontSize: 13, color: Brand.muted))),
                if (_payment != 'spaylater') CapSwitch(value: _capOverride ?? capDefault(kindCats[selected]), onChanged: (v) => setState(() => _capOverride = v)),
            ] else
              const Padding(padding: EdgeInsets.only(top: 10), child: Text('Income never changes your weekly cap.', style: TextStyle(fontSize: 13, color: Brand.muted))),
            const SizedBox(height: 18),
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(14),
              child: InputDecorator(decoration: const InputDecoration(labelText: 'Date', suffixIcon: Icon(Icons.calendar_today_outlined, size: 20)), child: Text(_date == todayKL() ? 'Today · ${shortDate(_date)}' : shortDate(_date), style: const TextStyle(fontSize: 16))),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
            const SizedBox(height: 22),
            FilledButton(onPressed: _saving ? null : () => _save(cats), child: Text(editing ? 'Save changes' : 'Save')),
          ],
        ),
      ),
    );
  }
}
