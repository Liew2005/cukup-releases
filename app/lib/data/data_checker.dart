import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data_check.dart';
import 'db.dart';
import 'providers.dart';
import 'receipt_photos.dart';

const _settledKey = 'meta.notdouble.';

/// Compares this phone with the server. Changes nothing. Throws an ApiException when the server cannot be reached.
Future<DataCheck> checkData(WidgetRef ref) async {
  final db = ref.read(dbProvider);
  final api = ref.read(apiProvider);
  final all = await api.syncAll();
  final rows = all?['transactions'] as List<dynamic>? ?? await api.transactionsSince(null);
  final photosThere = await api.photoIds();
  final waiting = {for (final o in await db.pendingOpsInOrder()) o.entityId};
  return compareData(
    local: await db.allTxns(),
    server: [for (final r in rows) Map<String, dynamic>.from(r as Map)],
    photosHere: await photosOnPhone(),
    photosThere: photosThere,
    waiting: waiting,
    settled: {for (final k in (await db.kvPrefix(_settledKey)).keys) k.substring(_settledKey.length)},
  );
}

/// Sends what the server is missing and fetches what this phone is missing, by having the next sync compare everything.
Future<void> repairData(WidgetRef ref, DataCheck c) async {
  final db = ref.read(dbProvider);
  for (final id in c.photosNotOnServer ?? const <String>[]) {
    await db.queuePhoto(id, 'put');
  }
  await db.dropKv('meta.reconciled');
  final sync = ref.read(syncProvider.notifier);
  await sync.run(); // one already running takes this along and returns at once: wait for it
  for (var i = 0; i < 60 && ref.context.mounted && ref.read(syncProvider).running; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

Future<void> notDouble(AppDatabase db, DoublePair p) => db.setKv('$_settledKey${p.key}', '1');
