import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../core/format.dart';
import '../core/ledger.dart';
import '../core/push_body.dart' show maxCents;
import '../core/quick.dart' show applyKey;
import '../core/split_bill.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/ledger.dart';
import '../data/location.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'cap_switch.dart';
import 'category_picker.dart';
import 'chips.dart';
import 'dup_dialog.dart';
import 'friend_picker.dart';
import 'once.dart';
import 'payment_picker.dart';

/// The key under which the method last used at a shop is remembered (synced with the other settings).
String payMethodKey(String shop) => 'paymethod.${shop.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()}';

/// Fast spending entry: where, a description, category, how you paid, the amount, save.
/// Splitting with friends sits behind a switch so the page stays short.
class QuickPage extends ConsumerStatefulWidget {
  const QuickPage({super.key, this.accountId});
  final int? accountId; // already picked, when opened from an account
  @override
  ConsumerState<QuickPage> createState() => _QuickPageState();
}

class _QuickPageState extends ConsumerState<QuickPage> with Once {
  String _amount = '';
  final _name = TextEditingController();
  final _note = TextEditingController();
  int? _catId; // chosen category; follows the shop's learned category until you tap one yourself
  bool _catManual = false;
  String? _method; // payment method name; follows the shop's last one until you tap one yourself
  String _payType = 'ewallet';
  bool _methodManual = false;
  bool? _capOverride; // null follows the category
  bool _splitting = false;
  Set<String> _friends = {}; // friends sharing this bill; empty means it is all yours
  bool _treat = false;
  bool _saving = false;
  String? _error;
  late final SpotGrab _spot; // where you are, found while you type

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_typed);
    _spot = SpotGrab(ref.read(dbProvider));
    final a = ref.read(accountsProvider).where((x) => x.id == widget.accountId).firstOrNull;
    if (a != null) {
      _method = a.name;
      _payType = a.type;
      _methodManual = true;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_typed);
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  void _press(String key) => setState(() {
        _amount = applyKey(_amount, key);
        _error = null;
      });

  /// On a laptop the amount can be typed too, whenever the cursor is not in a text box.
  bool _typed(KeyEvent e) {
    if (e is KeyUpEvent || !(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    final at = FocusManager.instance.primaryFocus?.context;
    if (at != null && (at.widget is EditableText || at.findAncestorWidgetOfExactType<EditableText>() != null)) return false;
    final key = e.logicalKey == LogicalKeyboardKey.backspace ? 'back' : e.character ?? '';
    if (key != 'back' && !RegExp(r'^[0-9.]$').hasMatch(key)) return false;
    _press(key);
    return true;
  }

  /// Typing a shop you have used before brings back its usual category and payment method.
  Future<void> _nameChanged(String v) async {
    final shop = v.trim();
    if (shop.isEmpty) return;
    final db = ref.read(dbProvider);
    if (!_catManual) {
      final learned = await db.getRule(shop);
      if (learned != null && mounted && !_catManual && _name.text == v) setState(() => _catId = learned);
    }
    if (!_methodManual) {
      final name = await db.getKv(payMethodKey(shop));
      final m = (ref.read(paymentMethodsProvider).asData?.value ?? builtInMethods).where((x) => x.name == name).firstOrNull;
      if (m != null && mounted && !_methodManual && _name.text == v) {
        setState(() {
          _method = m.name;
          _payType = m.type;
        });
      }
    }
  }

  /// Even split of the bill: you and the friends who came. A treat puts it all on you.
  Map<String, int> _split(int cents) => _friends.isEmpty ? {me: cents} : splitTotals([Slot(cents, {me, ..._friends}, treat: _treat)], cents);

  Future<void> _save(List<Cat> cats, PayMethod fallbackMethod) => once(() => _saveNow(cats, fallbackMethod), failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _saveNow(List<Cat> cats, PayMethod fallbackMethod) async {
    final bill = parseCents(_amount);
    final cents = bill == null ? null : (_split(bill)[me] ?? 0); // only your share is your spending
    final name = _name.text.trim();
    final note = _note.text.trim();
    if (cents == null || cents <= 0) return setState(() => _error = 'Key in an amount first.');
    if (bill! > maxCents) return setState(() => _error = 'That amount is too large.');
    if (name.isEmpty) return setState(() => _error = 'Where did you spend it?');
    final db = ref.read(dbProvider);
    final spendCats = cats.where((c) => c.kind == 'spend');
    var catId = _catId ?? await db.getRule(name);
    if (!spendCats.any((c) => c.id == catId)) catId = spendCats.firstOrNull?.id; // deleted since: use the one shown as picked
    if (catId == null) return setState(() => _error = 'Categories have not loaded yet. Open Home once while online.');
    final method = _method ?? fallbackMethod.name;
    final type = _method == null ? fallbackMethod.type : _payType;
    setState(() {
      _saving = true;
      _error = null;
    });
    if (!mounted) return;
    final dup = await askDuplicate(context, ref, merchant: name, amountCents: cents, date: todayKL(), paidCents: bill);
    if (dup.answer != DupAnswer.save) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final now = nowIso();
    final txnId = const Uuid().v4();
    final spot = _spot.now;
    final sync = ref.read(syncProvider.notifier);
    final catName = cats.where((c) => c.id == catId).firstOrNull?.name;
    await db.saveTxn(
      TxnsCompanion.insert(
        id: txnId,
        spentAt: todayKL(),
        merchant: name,
        amountCents: cents,
        categoryId: catId,
        paymentType: type,
        createdAt: now,
        updatedAt: now,
        paymentMethod: Value(method),
        receiptTotalCents: Value(_splitting && _friends.isNotEmpty ? bill : null),
        direction: const Value('spend'),
        countsTowardCap: Value(type != 'spaylater' && (_capOverride ?? capDefault(catName))),
        note: Value(note.isEmpty ? null : note),
        source: const Value('quick'),
        lat: Value(spot?.lat),
        lng: Value(spot?.lng),
      ),
      const [],
    );
    await db.learnRule(name, catId);
    await db.setKv(payMethodKey(name), method);
    if (dup.waiting != null) await kept(() => ref.read(detectedProvider.notifier).combine(dup.waiting!, txnId));
    var splitKept = true;
    if (_splitting && _friends.isNotEmpty) {
      final split = _split(bill);
      splitKept = await kept(() => ref.read(ledgerProvider.notifier).saveSplit(txnId, {'att': _friends.toList(), 'treatAll': _treat, 'lines': const []}, [
        for (final f in _friends)
          if ((split[f] ?? 0) > 0) Debt(id: const Uuid().v4(), friendId: f, date: todayKL(), title: note.isEmpty ? name : '$name · $note', cents: split[f]!, items: const ['even split'], txnId: txnId),
      ]));
    }
    sync.run();
    if (spot == null) _spot.addLater(db, txnId, sync.run); // Save does not wait for the location
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    context.pop();
    if (!splitKept) {
      messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(splitLost(cents)), duration: const Duration(seconds: 8)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(categoriesProvider).asData?.value ?? const <Cat>[];
    final methods = ref.watch(paymentMethodsProvider).asData?.value ?? builtInMethods;
    final fallback = methods.first;
    final cents = parseCents(_amount);
    final spendCats = cats.where((c) => c.kind == 'spend').toList();
    final selectedCat = _catId != null && spendCats.any((c) => c.id == _catId) ? _catId : spendCats.firstOrNull?.id;
    final payType = _method == null ? fallback.type : _payType;
    final split = _splitting && _friends.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => context.pop()),
        title: const Text('Quick add', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [TextButton(onPressed: () => context.pushReplacement('/add'), child: const Text('More options', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w600)))],
      ),
      body: SafeArea(
        child: Column(children: [
          // The form: scrolls when there are many categories, methods or friends.
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(controller: _name, textCapitalization: TextCapitalization.words, onChanged: _nameChanged, decoration: const InputDecoration(labelText: 'Where')),
                const SizedBox(height: 10),
                DescriptionField(controller: _note),
                const SizedBox(height: 16),
                const FieldLabel('Category'),
                CategoryPicker(
                  kind: 'spend',
                  selected: selectedCat,
                  onSelected: (id) => setState(() {
                    _catId = id;
                    _catManual = true;
                  }),
                ),
                const SizedBox(height: 16),
                const FieldLabel('Paid with'),
                PaymentPicker(
                  selected: _method ?? fallback.name,
                  onSelected: (m) => setState(() {
                    _method = m.name;
                    _payType = m.type;
                    _methodManual = true;
                  }),
                ),
                if (payType == 'spaylater')
                  const Padding(padding: EdgeInsets.only(top: 8), child: Text('Stays out of your weekly cap. It goes on the account\'s statement in Bills.', style: TextStyle(fontSize: 13, color: Brand.muted)))
                else
                  CapSwitch(value: _capOverride ?? capDefault(spendCats.where((c) => c.id == selectedCat).firstOrNull?.name), onChanged: (v) => setState(() => _capOverride = v)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Split with friends'),
                  subtitle: Text(_splitting ? 'Key in the whole bill. Only your share is your spending.' : 'Off: the whole amount is yours', style: const TextStyle(fontSize: 12, color: Brand.muted)),
                  value: _splitting,
                  activeThumbColor: Brand.paper,
                  activeTrackColor: Brand.forest,
                  onChanged: (v) => setState(() {
                    _splitting = v;
                    if (!v) {
                      _friends = {};
                      _treat = false;
                    }
                  }),
                ),
                if (_splitting) ...[
                  FriendChips(selected: _friends, onChanged: (s) => setState(() => _friends = s)),
                  if (_friends.isNotEmpty)
                    Row(children: [
                      Expanded(child: Text(cents == null || cents <= 0 ? 'Key in the bill to see the split.' : 'You pay ${rm(_split(cents)[me] ?? 0)}, they owe ${rm(cents - (_split(cents)[me] ?? 0))} in total', style: const TextStyle(fontSize: 13, color: Brand.muted))),
                      const Text('Treat', style: TextStyle(fontWeight: FontWeight.w600)),
                      Switch(value: _treat, activeThumbColor: Brand.paper, activeTrackColor: Brand.forest, onChanged: (v) => setState(() => _treat = v)),
                    ]),
                ],
              ]),
            ),
          ),
          // Always on screen: the amount, the keypad and Save.
          Container(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
            child: Column(children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_amount.isEmpty ? 'RM 0' : 'RM $_amount', style: TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: -1.6, color: _amount.isEmpty ? Brand.muted : Brand.forest)),
              ),
              if (split && cents != null && cents > 0) Text('Your share ${rm(_split(cents)[me] ?? 0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Brand.muted)),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
              const SizedBox(height: 4),
              _Keypad(onKey: _press),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _saving || cents == null || cents <= 0 ? null : () => _save(cats, fallback), child: const Text('Save')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey});
  final void Function(String) onKey;

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['.', '0', 'back'],
    ];
    return Column(children: [
      for (final row in rows)
        Row(children: [
          for (final k in row)
            Expanded(
              child: SizedBox(
                height: 52,
                child: TextButton(
                  onPressed: () => onKey(k),
                  child: k == 'back' ? const Icon(Icons.backspace_outlined, color: Brand.ink) : Text(k, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Brand.ink)),
                ),
              ),
            ),
        ]),
    ]);
  }
}
