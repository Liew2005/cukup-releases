import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/pay_types.dart';
import '../data/api.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'chips.dart';

/// Runs a payment-method change on the server, then reloads the list. Returns false (with a message shown) when it fails.
Future<bool> runMethodChange(BuildContext context, WidgetRef ref, Future<void> Function(ApiClient api) change, {String? done}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change(ref.read(apiProvider));
    await refreshPaymentMethods(ref.read(apiProvider), ref.read(dbProvider));
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.isNetwork ? 'Could not save. Changing payment methods needs a connection.' : e.message)));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
  }
  return false;
}

/// New or edit payment method dialog. Returns the method as saved, or null when cancelled or it failed.
Future<PayMethod?> editPaymentMethod(BuildContext context, WidgetRef ref, {PayMethod? method}) async {
  final name = TextEditingController(text: method?.name ?? '');
  var type = method?.type ?? 'credit_card';
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(method == null ? 'New payment method' : 'Edit payment method'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: name, autofocus: method == null, maxLength: 40, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name', hintText: 'AmBank Visa, Maybank debit, TNG')),
          const FieldLabel('Type'),
          PickChips<String>(options: payTypeLabels, selected: type, onSelected: (v) => set(() => type = v)),
          if (type == 'spaylater') const Padding(padding: EdgeInsets.only(top: 8), child: Text('SPayLater payments stay out of your weekly cap.', style: TextStyle(fontSize: 12, color: Brand.muted))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
        ],
      ),
    ),
  );
  final n = name.text.trim();
  if (ok != true || n.isEmpty || !context.mounted) return null;
  final saved = method == null || method.id < 0
      ? await runMethodChange(context, ref, (api) => api.addPaymentMethod(n, type), done: 'Added $n')
      : await runMethodChange(context, ref, (api) => api.putPaymentMethod(method.id, {'name': n, 'type': type}));
  return saved ? PayMethod(id: method?.id ?? 0, name: n, type: type, sortOrder: method?.sortOrder ?? 0) : null;
}

Future<bool> deletePaymentMethod(BuildContext context, WidgetRef ref, PayMethod m) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Delete ${m.name}?'),
      content: const Text('It is removed from the list. Entries already paid with it keep its name.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w800))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  return runMethodChange(context, ref, (api) => api.deletePaymentMethod(m.id), done: '${m.name} deleted');
}

/// Payment method chips used on every entry form: tap to pick, "+ New" to add one, hold a chip to rename, retype or delete it.
/// [selected] is the method's name.
class PaymentPicker extends ConsumerWidget {
  const PaymentPicker({super.key, required this.selected, required this.onSelected});
  final String? selected;
  final ValueChanged<PayMethod> onSelected;

  Future<void> _hold(BuildContext context, WidgetRef ref, PayMethod m) async {
    if (m.id < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Connect once to sync your payment methods, then you can edit them.')));
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 6), child: Text('${m.name} · ${payTypeLabels[m.type] ?? m.type}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Rename or change type'), onTap: () => Navigator.pop(s, 'edit')),
          ListTile(leading: const Icon(Icons.delete_outline, color: Brand.danger), title: const Text('Delete', style: TextStyle(color: Brand.danger)), onTap: () => Navigator.pop(s, 'delete')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (action == 'edit') {
      final saved = await editPaymentMethod(context, ref, method: m);
      if (saved != null && selected?.toLowerCase() == m.name.toLowerCase()) onSelected(saved); // keep the renamed one picked
    } else if (action == 'delete') {
      await deletePaymentMethod(context, ref, m);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final methods = ref.watch(paymentMethodsProvider).asData?.value ?? builtInMethods;
    final sel = selected?.toLowerCase();
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final m in methods)
        GestureDetector(
          onLongPress: () => _hold(context, ref, m),
          child: ChoiceChip(
            label: Text(m.name),
            selected: sel == m.name.toLowerCase(),
            onSelected: (_) => onSelected(m),
            selectedColor: Brand.forest,
            labelStyle: TextStyle(color: sel == m.name.toLowerCase() ? Brand.paper : Brand.ink, fontWeight: FontWeight.w600),
            showCheckmark: false,
            backgroundColor: Brand.card,
            side: const BorderSide(color: Brand.line),
          ),
        ),
      ActionChip(
        avatar: const Icon(Icons.add, size: 18, color: Brand.forest),
        label: const Text('New'),
        labelStyle: const TextStyle(color: Brand.forest, fontWeight: FontWeight.w600),
        backgroundColor: Colors.transparent,
        side: const BorderSide(color: Brand.line),
        onPressed: () async {
          final m = await editPaymentMethod(context, ref);
          if (m != null) onSelected(m);
        },
      ),
    ]);
  }
}
