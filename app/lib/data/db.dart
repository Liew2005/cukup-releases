import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../core/bills.dart' show billEntryId, isBillEntry;
import '../core/pay_types.dart';
import '../core/time.dart';

part 'db.g.dart';

@DataClassName('Cat')
class Categories extends Table {
  IntColumn get id => integer()();
  TextColumn get name => text()();
  TextColumn get kind => text()(); // spend | income
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get capDefault => boolean().withDefault(const Constant(true))(); // counts toward the weekly cap unless the entry says otherwise
  @override
  Set<Column> get primaryKey => {id};
}

/// Your accounts ("AmBank Visa", "TNG"). The type keeps the rules working; entries also keep the name.
@DataClassName('PayMethod')
class PaymentMethods extends Table {
  IntColumn get id => integer()();
  TextColumn get name => text()();
  TextColumn get type => text()(); // cash | debit | ewallet | credit_card | spaylater
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get bank => text().nullable()();
  TextColumn get last4 => text().nullable()(); // never more than the last 4 digits
  TextColumn get color => text().nullable()(); // a key of accountColors
  TextColumn get walletName => text().nullable()(); // what Google Wallet calls the card
  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('Txn')
class Txns extends Table {
  TextColumn get id => text()();
  TextColumn get spentAt => text()(); // YYYY-MM-DD
  TextColumn get merchant => text()();
  IntColumn get amountCents => integer()();
  IntColumn get receiptTotalCents => integer().nullable()();
  IntColumn get taxCents => integer().withDefault(const Constant(0))();
  TextColumn get direction => text().withDefault(const Constant('spend'))();
  IntColumn get categoryId => integer()();
  TextColumn get paymentType => text()();
  TextColumn get paymentMethod => text().nullable()(); // the method's name when saved; null on older entries
  BoolColumn get countsTowardCap => boolean().withDefault(const Constant(true))();
  TextColumn get note => text().nullable()(); // shown as Description
  TextColumn get source => text().withDefault(const Constant('manual'))();
  TextColumn get reference => text().nullable()();
  RealColumn get confidence => real().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();
  RealColumn get lat => real().nullable()(); // where you were when you paid
  RealColumn get lng => real().nullable()();
  TextColumn get place => text().nullable()(); // readable name for lat/lng, filled in when it can be looked up
  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TxnItem')
class TxnItems extends Table {
  TextColumn get id => text()();
  TextColumn get txnId => text()();
  TextColumn get name => text()();
  IntColumn get priceCents => integer()();
  BoolColumn get included => boolean().withDefault(const Constant(true))();
  @override
  Set<Column> get primaryKey => {id};
}

/// Changes waiting to reach the server. One row per entity; a newer edit replaces the older row.
class PendingOps extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get entityId => text().unique()();
  TextColumn get op => text()(); // put | delete
  TextColumn get rejected => text().nullable()(); // why the server refused it; null while it is still waiting to go up
}

@DataClassName('KvRow')
class Kv extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('Bill')
class Bills extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get kind => text().withDefault(const Constant('spaylater'))(); // spaylater | credit_card | rent | utilities | other
  TextColumn get dueDate => text()(); // YYYY-MM-DD
  IntColumn get amountCents => integer()();
  TextColumn get paidAt => text().nullable()(); // YYYY-MM-DD when paid
  @override
  Set<Column> get primaryKey => {id};
}

/// Repeating entries such as rent or a salary. They post themselves on the chosen day each month.
@DataClassName('RecurringItem')
class RecurringItems extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get direction => text().withDefault(const Constant('spend'))();
  IntColumn get amountCents => integer()();
  IntColumn get categoryId => integer()();
  TextColumn get paymentType => text().withDefault(const Constant('debit'))();
  TextColumn get paymentMethod => text().nullable()();
  IntColumn get dayOfMonth => integer().withDefault(const Constant(1))(); // 1 to 28
  BoolColumn get countsTowardCap => boolean().withDefault(const Constant(false))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  TextColumn get lastPosted => text().nullable()(); // YYYY-MM of the last month posted
  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Categories, PaymentMethods, Txns, TxnItems, PendingOps, Kv, Bills, RecurringItems])
class AppDatabase extends _$AppDatabase {
  // A Save on the banner runs apart from the open app, with its own connection: when both write at once, one waits for the
  // other instead of failing.
  AppDatabase()
      : super(driftDatabase(
          name: 'cukup',
          native: DriftNativeOptions(setup: (db) => db.execute('PRAGMA busy_timeout = 5000')),
          web: DriftWebOptions(sqlite3Wasm: Uri.parse('sqlite3.wasm'), driftWorker: Uri.parse('drift_worker.js')), // in web/, see docs/SETUP.md
        ));
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) await m.createTable(bills);
          if (from < 3) await m.createTable(recurringItems);
          if (from < 4) {
            await m.addColumn(categories, categories.capDefault);
            await customStatement("UPDATE categories SET cap_default = 0 WHERE name = 'Bills'");
          }
          if (from < 5) {
            await m.createTable(paymentMethods);
            await m.addColumn(txns, txns.paymentMethod);
            await m.addColumn(recurringItems, recurringItems.paymentMethod);
          }
          if (from < 6) {
            await m.addColumn(txns, txns.lat);
            await m.addColumn(txns, txns.lng);
            await m.addColumn(txns, txns.place);
          }
          if (from < 7) await m.addColumn(pendingOps, pendingOps.rejected);
          if (from >= 5 && from < 8) {
            // before 5 the table did not exist, and was made above with these
            await m.addColumn(paymentMethods, paymentMethods.bank);
            await m.addColumn(paymentMethods, paymentMethods.last4);
            await m.addColumn(paymentMethods, paymentMethods.color);
            await m.addColumn(paymentMethods, paymentMethods.walletName);
          }
        },
      );

  /// Empties this device's copy (the website does it on sign-out). The server keeps everything.
  Future<void> wipe() => transaction(() async {
        for (final t in allTables) {
          await delete(t).go();
        }
      });

  // ---- repeating entries ----
  static const recurringOpPrefix = 'rec:';

  Stream<List<RecurringItem>> watchRecurring() => (select(recurringItems)..orderBy([(r) => OrderingTerm.asc(r.dayOfMonth), (r) => OrderingTerm.asc(r.id)])).watch();
  Future<List<RecurringItem>> getRecurringAll() => select(recurringItems).get();
  Future<RecurringItem?> getRecurring(String id) => (select(recurringItems)..where((r) => r.id.equals(id))).getSingleOrNull();

  Future<void> saveRecurring(RecurringItemsCompanion r) => transaction(() async {
        await into(recurringItems).insertOnConflictUpdate(r);
        await _queue('$recurringOpPrefix${r.id.value}', 'put');
      });

  Future<void> setRecurringPosted(String id, String month) => transaction(() async {
        await (update(recurringItems)..where((r) => r.id.equals(id))).write(RecurringItemsCompanion(lastPosted: Value(month)));
        await _queue('$recurringOpPrefix$id', 'put');
      });

  Future<void> deleteRecurring(String id) => transaction(() async {
        await (delete(recurringItems)..where((r) => r.id.equals(id))).go();
        await _queue('$recurringOpPrefix$id', 'delete');
      });

  Future<void> saveRecurringFromServer(RecurringItemsCompanion r) => into(recurringItems).insertOnConflictUpdate(r);

  Future<void> removeRecurringNotIn(Set<String> ids) async {
    for (final r in await getRecurringAll()) {
      if (!ids.contains(r.id) && !await hasPending('$recurringOpPrefix${r.id}')) {
        await (delete(recurringItems)..where((x) => x.id.equals(r.id))).go();
      }
    }
  }

  // ---- bills ----
  /// Pending-op ids for bills are prefixed so they never clash with transaction ids.
  static const billOpPrefix = 'bill:';

  Stream<List<Bill>> watchBills() => (select(bills)..orderBy([(b) => OrderingTerm.asc(b.dueDate), (b) => OrderingTerm.asc(b.id)])).watch();
  Future<List<Bill>> getBills() => (select(bills)..orderBy([(b) => OrderingTerm.asc(b.dueDate)])).get();
  Future<Bill?> getBill(String id) => (select(bills)..where((b) => b.id.equals(id))).getSingleOrNull();

  Future<void> saveBill(BillsCompanion b) => transaction(() async {
        await into(bills).insertOnConflictUpdate(b);
        await _queue('$billOpPrefix${b.id.value}', 'put');
      });

  Future<void> deleteBill(String id) => transaction(() async {
        await (delete(bills)..where((b) => b.id.equals(id))).go();
        await _queue('$billOpPrefix$id', 'delete');
      });

  Future<void> saveBillFromServer(BillsCompanion b) => into(bills).insertOnConflictUpdate(b);

  /// Server is the source of truth for bills it still has: drop local rows it no longer lists (unless a local change is pending).
  Future<void> removeBillsNotIn(Set<String> ids) async {
    for (final b in await getBills()) {
      if (!ids.contains(b.id) && !await hasPending('$billOpPrefix${b.id}')) {
        await (delete(bills)..where((x) => x.id.equals(b.id))).go();
      }
    }
  }

  // ---- reads ----
  Stream<List<Txn>> watchTxns({int? limit}) {
    final q = select(txns)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([(t) => OrderingTerm.desc(t.spentAt), (t) => OrderingTerm.desc(t.createdAt)]);
    if (limit != null) q.limit(limit);
    return q.watch();
  }

  Stream<List<PayMethod>> watchPaymentMethods() => (select(paymentMethods)..orderBy([(p) => OrderingTerm.asc(p.sortOrder), (p) => OrderingTerm.asc(p.id)])).watch();

  Future<List<PayMethod>> getPaymentMethods() => (select(paymentMethods)..orderBy([(p) => OrderingTerm.asc(p.sortOrder), (p) => OrderingTerm.asc(p.id)])).get();

  /// An account got a new name on the server: do the same to what this phone holds. [at] is the time the server gave its
  /// own copies. A change still waiting to go up is made newer than that, or the server would take it for an old one.
  Future<void> renameAccount(String from, String to, String at) => transaction(() async {
        final label = payTypeLabels.entries.where((e) => e.value.toLowerCase() == from.toLowerCase()).firstOrNull?.key ?? '';
        const paidWithIt = "direction = 'spend' AND (lower(payment_method) = lower(?2) OR (COALESCE(trim(payment_method), '') = '' AND payment_type = ?3))";
        final after = DateTime.parse(at).toUtc().add(const Duration(milliseconds: 1)).toIso8601String();
        final names = [Variable.withString(to), Variable.withString(from), Variable.withString(label)];
        await customUpdate(
          'UPDATE txns SET payment_method = ?1, updated_at = CASE WHEN updated_at < ?4 AND id IN (SELECT entity_id FROM pending_ops) THEN ?4 ELSE updated_at END WHERE $paidWithIt',
          variables: [...names, Variable.withString(after)],
          updates: {txns},
        );
        await customUpdate('UPDATE recurring_items SET payment_method = ?1 WHERE $paidWithIt', variables: names, updates: {recurringItems});
        await customUpdate('UPDATE kv SET value = ?1 WHERE "key" LIKE \'paymethod.%\' AND lower(value) = lower(?2)', variables: names.sublist(0, 2), updates: {kv});
      });

  Future<void> replacePaymentMethods(List<PaymentMethodsCompanion> rows) => transaction(() async {
        await delete(paymentMethods).go();
        for (final r in rows) {
          await into(paymentMethods).insert(r);
        }
      });

  Stream<List<Cat>> watchCategories() => (select(categories)..orderBy([(c) => OrderingTerm.asc(c.sortOrder)])).watch();

  /// Spending that counts toward the weekly cap, between two dates inclusive.
  Stream<int> watchCapSpent(String from, String to) {
    return customSelect(
      "SELECT COALESCE(SUM(amount_cents), 0) AS c FROM txns "
      "WHERE deleted_at IS NULL AND direction = 'spend' AND counts_toward_cap = 1 AND spent_at BETWEEN ?1 AND ?2",
      variables: [Variable<String>(from), Variable<String>(to)],
      readsFrom: {txns},
    ).watchSingle().map((r) => r.read<int>('c'));
  }

  /// Cap-counting spend per day (date -> cents), between two dates inclusive. Same filter as [watchCapSpent].
  Stream<Map<String, int>> watchDailyCapSpent(String from, String to) {
    return customSelect(
      "SELECT spent_at AS d, COALESCE(SUM(amount_cents), 0) AS c FROM txns "
      "WHERE deleted_at IS NULL AND direction = 'spend' AND counts_toward_cap = 1 AND spent_at BETWEEN ?1 AND ?2 GROUP BY spent_at",
      variables: [Variable<String>(from), Variable<String>(to)],
      readsFrom: {txns},
    ).watch().map((rows) => {for (final r in rows) r.read<String>('d'): r.read<int>('c')});
  }

  // ---- merchant rules (learned from the category the user picks; stored on this phone) ----
  static String ruleKey(String merchant) => 'rule.${merchant.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim()}';

  /// The category remembered for a shop, or null. One that has since been deleted is not handed out:
  /// saving with it would be refused by the server.
  Future<int?> getRule(String merchant) async {
    if (merchant.trim().isEmpty) return null;
    final id = int.tryParse(await getKv(ruleKey(merchant)) ?? '');
    if (id == null) return null;
    final cats = await getCategories();
    return cats.isEmpty || cats.any((c) => c.id == id && c.kind == 'spend') ? id : null;
  }

  /// A category was deleted: shops remembered under it follow its entries to [to]. Without this a new category
  /// that is given the same number would inherit them.
  Future<void> moveRules(int from, int to) =>
      customUpdate('UPDATE kv SET value = ?1 WHERE "key" LIKE \'rule.%\' AND value = ?2', variables: [Variable.withString('$to'), Variable.withString('$from')], updates: {kv});

  Future<List<Cat>> getCategories() => (select(categories)..orderBy([(c) => OrderingTerm.asc(c.sortOrder)])).get();

  /// Makes sure an entry about to be sent has a category that exists: Other when its own is gone.
  Future<Txn> withKnownCategory(Txn t) async {
    final cats = (await getCategories()).where((c) => c.kind == t.direction).toList();
    if (cats.isEmpty || cats.any((c) => c.id == t.categoryId)) return t;
    final to = cats.where((c) => c.name == 'Other' || c.name == 'Other income').firstOrNull ?? cats.first;
    await (update(txns)..where((x) => x.id.equals(t.id))).write(TxnsCompanion(categoryId: Value(to.id)));
    return t.copyWith(categoryId: to.id);
  }

  Future<void> learnRule(String merchant, int categoryId) {
    if (merchant.trim().isEmpty) return Future.value();
    return setKv(ruleKey(merchant), '$categoryId');
  }

  Stream<int> watchCapCents() => (select(kv)..where((k) => k.key.equals('setting.weekly_cap_cents')))
      .watchSingleOrNull()
      .map((r) => int.tryParse(r?.value ?? '') ?? 25000);

  Stream<int> watchPendingCount() => customSelect('SELECT COUNT(*) AS c FROM pending_ops WHERE rejected IS NULL', readsFrom: {pendingOps}).watchSingle().map((r) => r.read<int>('c'));

  /// Changes the server refused, oldest first. They stay here until they are edited, deleted or accepted.
  Stream<List<PendingOp>> watchRejected() => (select(pendingOps)
        ..where((p) => p.rejected.isNotNull())
        ..orderBy([(p) => OrderingTerm.asc(p.seq)]))
      .watch();

  Future<void> rejectOp(int seq, String why) => (update(pendingOps)..where((p) => p.seq.equals(seq))).write(PendingOpsCompanion(rejected: Value(why)));

  /// Gives refused changes another go (when asked, and once each time the app starts, in case an update fixed the cause).
  Future<void> retryRejected() => (update(pendingOps)..where((p) => p.rejected.isNotNull())).write(const PendingOpsCompanion(rejected: Value(null)));

  Stream<Txn?> watchTxn(String id) => (select(txns)..where((t) => t.id.equals(id))).watchSingleOrNull();
  Stream<List<TxnItem>> watchItems(String txnId) => (select(txnItems)..where((i) => i.txnId.equals(txnId))).watch();

  Future<Txn?> getTxn(String id) => (select(txns)..where((t) => t.id.equals(id))).getSingleOrNull();
  Future<List<TxnItem>> getItems(String txnId) => (select(txnItems)..where((i) => i.txnId.equals(txnId))).get();
  Future<List<TxnItemsCompanion>> getItemsCompanions(String txnId) async => [for (final i in await getItems(txnId)) i.toCompanion(true)];

  /// Entries with a position but no place name yet, newest first.
  Future<List<Txn>> txnsWithoutPlace(int max) => (select(txns)
        ..where((t) => t.lat.isNotNull() & t.lng.isNotNull() & t.place.isNull() & t.deletedAt.isNull())
        ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
        ..limit(max))
      .get();

  // ---- receipt photos ----
  static const photoOpPrefix = 'img:';
  Future<void> queuePhoto(String txnId, String op) => _queue('$photoOpPrefix$txnId', op);

  /// Counted spending (what the weekly cap sees) for the week starting [monday].
  Future<int> weekSpentFor(String monday) async {
    final end = DateTime.parse(monday).add(const Duration(days: 6));
    final endYmd = '${end.year.toString().padLeft(4, '0')}-${end.month.toString().padLeft(2, '0')}-${end.day.toString().padLeft(2, '0')}';
    final rows = await customSelect(
      "SELECT COALESCE(SUM(amount_cents), 0) AS c FROM txns WHERE deleted_at IS NULL AND direction = 'spend' AND counts_toward_cap = 1 AND spent_at BETWEEN ?1 AND ?2",
      variables: [Variable.withString(monday), Variable.withString(endYmd)],
    ).get();
    return rows.first.read<int>('c');
  }

  /// All values stored under keys that start with [prefix].
  Future<List<String>> kvValuesWithPrefix(String prefix) async {
    final rows = await customSelect('SELECT value FROM kv WHERE "key" LIKE ?1', variables: [Variable.withString('$prefix%')]).get();
    return [for (final r in rows) r.read<String>('value')];
  }

  Future<String?> getKv(String key) async => (await (select(kv)..where((k) => k.key.equals(key))).getSingleOrNull())?.value;
  /// Every stored value whose key starts with [prefix].
  Future<Map<String, String>> kvPrefix(String prefix) async => {for (final r in await (select(kv)..where((k) => k.key.like('$prefix%'))).get()) r.key: r.value};
  Stream<Map<String, String>> watchKvPrefixes(List<String> prefixes) => (select(kv)..where((k) => Expression.or([for (final p in prefixes) k.key.like('$p%')])))
      .watch()
      .map((rows) => {for (final r in rows) r.key: r.value});
  Future<void> dropKv(String key) => (delete(kv)..where((k) => k.key.equals(key))).go();
  Future<void> setKv(String key, String value) => into(kv).insertOnConflictUpdate(KvCompanion.insert(key: key, value: value));

  // ---- local writes (each one also queues a push) ----
  Future<void> saveTxn(TxnsCompanion t, List<TxnItemsCompanion> items) => transaction(() async {
        await into(txns).insertOnConflictUpdate(t);
        await (delete(txnItems)..where((i) => i.txnId.equals(t.id.value))).go();
        for (final i in items) {
          await into(txnItems).insert(i);
        }
        await _queue(t.id.value, 'put');
      });

  /// Same as saveTxn but for rows that came from the server, so nothing is queued to push back.
  Future<void> saveTxnFromServer(TxnsCompanion t, List<TxnItemsCompanion> items) => transaction(() async {
        await into(txns).insertOnConflictUpdate(t);
        await (delete(txnItems)..where((i) => i.txnId.equals(t.id.value))).go();
        for (final i in items) {
          await into(txnItems).insertOnConflictUpdate(i);
        }
      });

  Future<void> softDelete(String id) => transaction(() async {
        final now = nowIso();
        await (update(txns)..where((t) => t.id.equals(id))).write(TxnsCompanion(deletedAt: Value(now), updatedAt: Value(now)));
        await _queue(id, 'delete');
        await _tickBill(id, null);
      });

  /// Deleting the entry of a paid bill makes the bill unpaid, and bringing it back makes it paid.
  Future<void> _tickBill(String entryId, String? paidAt) async {
    if (!isBillEntry(entryId)) return;
    final b = await getBill(entryId.substring(billEntryId('').length));
    if (b != null) await saveBill(b.copyWith(paidAt: Value(paidAt)).toCompanion(false));
  }

  Future<void> restore(String id) => transaction(() async {
        await (update(txns)..where((t) => t.id.equals(id))).write(TxnsCompanion(deletedAt: const Value(null), updatedAt: Value(nowIso())));
        await _queue(id, 'put');
        await _tickBill(id, (await getTxn(id))?.spentAt);
      });

  Future<void> _queue(String id, String op) async {
    await (delete(pendingOps)..where((p) => p.entityId.equals(id))).go();
    await into(pendingOps).insert(PendingOpsCompanion.insert(entityId: id, op: op));
  }

  // ---- sync helpers ----
  Future<List<PendingOp>> pendingOpsInOrder() => (select(pendingOps)..orderBy([(p) => OrderingTerm.asc(p.seq)])).get();

  /// The changes to send now: everything waiting except what the server already refused.
  Future<List<PendingOp>> opsToSend() => (select(pendingOps)
        ..where((p) => p.rejected.isNull())
        ..orderBy([(p) => OrderingTerm.asc(p.seq)]))
      .get();

  /// Sends an entry again: the server turned out not to have it, or to have an older copy.
  Future<void> requeue(Txn t) => _queue(t.id, t.deletedAt == null ? 'put' : 'delete');

  Future<List<Txn>> allTxns() => select(txns).get();

  /// Spending that counts toward the weekly cap although its category is set to stay out. Before 2.1.3 a category's own
  /// setting was often not seen when saving. Bills was always handled correctly, and repeating entries have their own switch.
  Future<List<Txn>> capSuspects() async {
    final out = {for (final c in await getCategories()) if (c.kind == 'spend' && !c.capDefault && c.name != 'Bills') c.id};
    if (out.isEmpty) return const [];
    return (select(txns)
          ..where((t) => t.direction.equals('spend') & t.source.equals('recurring').not() & t.deletedAt.isNull() & t.countsTowardCap.equals(true) & t.paymentType.equals('spaylater').not() & t.categoryId.isIn(out))
          ..orderBy([(t) => OrderingTerm.desc(t.spentAt)]))
        .get();
  }

  /// Only clears the row if it was not replaced by a newer edit while the push was in flight.
  Future<void> clearOp(int seq) => (delete(pendingOps)..where((p) => p.seq.equals(seq))).go();

  Future<bool> hasPending(String entityId) async => (await (select(pendingOps)..where((p) => p.entityId.equals(entityId))).getSingleOrNull()) != null;

  Future<void> replaceCategories(List<CategoriesCompanion> rows) => transaction(() async {
        await delete(categories).go();
        for (final r in rows) {
          await into(categories).insert(r);
        }
      });
}


