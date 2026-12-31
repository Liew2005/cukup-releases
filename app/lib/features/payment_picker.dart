import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/pay_types.dart';
import '../data/api.dart';
import '../data/bill_pay.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'account_edit_page.dart';

/// Accounts live on the server, so the five built-in ones can only be changed once its list has arrived.
void needsFirstSync(BuildContext context) =>
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Connect once to sync your accounts, then you can edit them.')));

/// Runs an account change on the server, then reloads the list. Returns false (with a message shown) when it fails.
Future<bool> runMethodChange(BuildContext context, WidgetRef ref, Future<void> Function(ApiClient api) change, {String? done}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change(ref.read(apiProvider));
    await refreshPaymentMethods(ref.read(apiProvider), ref.read(dbProvider));
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.isNetwork ? 'Could not save. Changing accounts needs a connection.' : e.message)));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
  }
  return false;
}

/// Opens the account form. Returns the account as saved, or null when nothing was saved.
Future<PayMethod?> editPaymentMethod(BuildContext context, WidgetRef ref, {PayMethod? method}) async {
  if (method != null && method.id < 0) {
    needsFirstSync(context);
    return null;
  }
  return Navigator.of(context, rootNavigator: true).push<PayMethod>(MaterialPageRoute(builder: (_) => AccountEditPage(account: method)));
}

Future<bool> deletePaymentMethod(BuildContext context, WidgetRef ref, PayMethod m) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Delete ${m.name}?'),
      content: const Text('The card goes away. Entries paid with it stay, on a card called Deleted accounts.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w800))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final gone = await runMethodChange(context, ref, (api) => api.deletePaymentMethod(m.id), done: '${m.name} deleted');
  if (gone) await clearStatementDates(ref.read(dbProvider), m.id);
  return gone;
}

/// Account chips used on every entry form: tap to pick, "+ New" to add one, hold a chip to edit or delete it.
/// [selected] is the account's name.
class PaymentPicker extends ConsumerWidget {
  const PaymentPicker({super.key, required this.selected, required this.onSelected});
  final String? selected;
  final ValueChanged<PayMethod> onSelected;

  Future<void> _hold(BuildContext context, WidgetRef ref, PayMethod m) async {
    if (m.id < 0) return needsFirstSync(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 6), child: Text('${m.name} · ${payTypeLabels[m.type] ?? m.type}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Edit account'), onTap: () => Navigator.pop(s, 'edit')),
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
    final methods = ref.watch(accountsProvider);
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
