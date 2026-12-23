import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

typedef _Refused = ({String title, String detail, String why, String? route});

final _refusedProvider = FutureProvider.autoDispose<List<_Refused>>((ref) async {
  final ops = ref.watch(rejectedProvider).asData?.value ?? const <PendingOp>[];
  final db = ref.read(dbProvider);
  final out = <_Refused>[];
  for (final op in ops) {
    final why = op.rejected ?? '';
    final id = op.entityId;
    if (id.startsWith(AppDatabase.billOpPrefix)) {
      final b = await db.getBill(id.substring(AppDatabase.billOpPrefix.length));
      out.add((title: b?.name ?? 'A deleted bill', detail: b == null ? 'Bill' : 'Bill, ${rm(b.amountCents)}', why: why, route: b == null ? null : '/bills'));
    } else if (id.startsWith(AppDatabase.recurringOpPrefix)) {
      final r = await db.getRecurring(id.substring(AppDatabase.recurringOpPrefix.length));
      out.add((title: r?.title ?? 'A deleted repeating entry', detail: 'Repeating entry', why: why, route: r == null ? null : '/recurring'));
    } else if (id.startsWith(AppDatabase.photoOpPrefix)) {
      final t = await db.getTxn(id.substring(AppDatabase.photoOpPrefix.length));
      out.add((title: t?.merchant ?? 'A deleted entry', detail: 'Receipt photo', why: why, route: t == null ? null : '/txn/${t.id}'));
    } else {
      final t = await db.getTxn(id);
      final live = t != null && t.deletedAt == null;
      out.add((title: t?.merchant ?? 'Entry', detail: t == null ? '' : '${rm(t.amountCents)}, ${shortDate(t.spentAt)}${live ? '' : ' (deleted)'}', why: why, route: live ? '/txn/$id' : null));
    }
  }
  return out;
});

/// Changes the server refused. They are safe on this phone but not backed up until they go through.
class AttentionPage extends ConsumerWidget {
  const AttentionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(_refusedProvider).asData?.value ?? const <_Refused>[];
    final running = ref.watch(syncProvider).running;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        title: const Text('Needs attention', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          Text(
            items.isEmpty ? 'Everything is on your server.' : 'Your server did not accept these. They are safe on this phone, but not backed up yet. Open one to fix it, or try again.',
            style: const TextStyle(color: Brand.muted, height: 1.4),
          ),
          const SizedBox(height: 14),
          for (final i in items)
            InkWell(
              onTap: i.route == null ? null : () => i.route == '/bills' ? context.go('/bills') : context.push(i.route!),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(i.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      if (i.detail.isNotEmpty) Text(i.detail, style: const TextStyle(fontSize: 13, color: Brand.muted)),
                      const SizedBox(height: 4),
                      Text('Server said: ${i.why}', style: const TextStyle(fontSize: 13, color: Brand.danger)),
                    ]),
                  ),
                  if (i.route != null) const Icon(Icons.chevron_right, color: Brand.muted),
                ]),
              ),
            ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 18),
            FilledButton(
              onPressed: running
                  ? null
                  : () async {
                      await ref.read(dbProvider).retryRejected();
                      await ref.read(syncProvider.notifier).run();
                    },
              child: Text(running ? 'Trying again...' : 'Try again'),
            ),
          ],
        ]),
      ),
    );
  }
}
