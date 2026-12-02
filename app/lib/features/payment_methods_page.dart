import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/pay_types.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'payment_picker.dart';

/// Settings > Payment methods: your cards and wallets, each with a type. Also editable from any entry form.
class PaymentMethodsPage extends ConsumerWidget {
  const PaymentMethodsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final methods = ref.watch(paymentMethodsProvider).asData?.value ?? builtInMethods;
    final synced = methods.every((m) => m.id > 0);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        title: const Text('Payment methods', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [IconButton(icon: const Icon(Icons.add), tooltip: 'New payment method', onPressed: () => editPaymentMethod(context, ref))],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 28), children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              synced
                  ? 'Add your cards and wallets, like AmBank Visa or TNG. The type decides the rules: SPayLater stays out of your weekly cap.'
                  : 'These are the built-in types. Connect once to sync, then add your own.',
              style: const TextStyle(fontSize: 13, color: Brand.muted, height: 1.4),
            ),
          ),
          Container(
            decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.line)),
            child: Column(children: [
              for (var i = 0; i < methods.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: Brand.line),
                ListTile(
                  title: Text(methods[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(payTypeLabels[methods[i].type] ?? methods[i].type, style: const TextStyle(fontSize: 12, color: Brand.muted)),
                  onTap: synced ? () => editPaymentMethod(context, ref, method: methods[i]) : null,
                  trailing: synced && methods.length > 1
                      ? IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete ${methods[i].name}', color: Brand.muted, onPressed: () => deletePaymentMethod(context, ref, methods[i]))
                      : null,
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
