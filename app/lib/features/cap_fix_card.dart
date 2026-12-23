import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

const _askedKey = 'meta.capfix';

final _suspectsProvider = FutureProvider.autoDispose<List<Txn>>((ref) async {
  ref.watch(categoriesProvider);
  final db = ref.read(dbProvider);
  return await db.getKv(_askedKey) == null ? db.capSuspects() : const [];
});

/// Asked once: before 2.1.3, entries could count toward the weekly cap even when their category is set to stay out.
/// Nothing changes until you pick which ones to correct.
class CapFixCard extends ConsumerWidget {
  const CapFixCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(_suspectsProvider).asData?.value ?? const <Txn>[];
    if (list.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.amber, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${list.length} past ${list.length == 1 ? 'entry' : 'entries'} may be in your weekly cap by mistake', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('They are in a category you keep out of the cap, but were saved as counting.', style: TextStyle(fontSize: 13, color: Brand.muted)),
        const SizedBox(height: 10),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          onPressed: () async {
            await showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Brand.paper, showDragHandle: true, builder: (_) => _CapFixSheet(list));
            ref.invalidate(_suspectsProvider);
          },
          child: const Text('Check them'),
        ),
      ]),
    );
  }
}

class _CapFixSheet extends ConsumerStatefulWidget {
  const _CapFixSheet(this.list);
  final List<Txn> list;
  @override
  ConsumerState<_CapFixSheet> createState() => _CapFixSheetState();
}

class _CapFixSheetState extends ConsumerState<_CapFixSheet> {
  late final Set<String> _picked = {for (final t in widget.list) t.id};
  bool _busy = false;

  Future<void> _done({required bool fix}) async {
    setState(() => _busy = true);
    final db = ref.read(dbProvider);
    if (fix) {
      for (final old in widget.list.where((t) => _picked.contains(t.id))) {
        final t = await db.getTxn(old.id);
        if (t == null || t.deletedAt != null) continue;
        await db.saveTxn(t.toCompanion(true).copyWith(countsTowardCap: const Value(false), updatedAt: Value(nowIso())), await db.getItemsCompanions(t.id));
      }
      ref.read(syncProvider.notifier).run();
    }
    await db.setKv(_askedKey, '1');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final names = {for (final c in ref.watch(categoriesProvider).asData?.value ?? const <Cat>[]) c.id: c.name};
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Take these out of the weekly cap?', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Untick any you want to keep counting. Past weeks and carried-over amounts are worked out again.', style: TextStyle(fontSize: 13, color: Brand.muted)),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final t in widget.list)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  activeColor: Brand.forest,
                  value: _picked.contains(t.id),
                  onChanged: (v) => setState(() => v == true ? _picked.add(t.id) : _picked.remove(t.id)),
                  title: Text('${rm(t.amountCents)} at ${t.merchant}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${names[t.categoryId] ?? ''}, ${shortDate(t.spentAt)}', style: const TextStyle(fontSize: 12, color: Brand.muted)),
                ),
            ]),
          ),
          const SizedBox(height: 10),
          FilledButton(onPressed: _busy || _picked.isEmpty ? null : () => _done(fix: true), child: Text('Take out ${_picked.length}')),
          Center(child: TextButton(onPressed: _busy ? null : () => _done(fix: false), child: const Text('Leave them all as they are', style: TextStyle(color: Brand.muted)))),
        ]),
      ),
    );
  }
}
