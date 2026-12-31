import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb, mapEquals, setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'app_state.dart';
import 'ledger.dart' show ledgerStamp, syncLedger;
import 'location.dart' show fillMissingPlaces;
import 'receipt_photos.dart' show photoBytes;
import 'new_cards.dart';
import 'notifications.dart';
import 'recurring_poster.dart';
import 'scan_service.dart';
import 'sweeps.dart' show sweepTickProvider;
import 'db.dart';
import 'today.dart';
import '../core/accounts.dart';
import '../core/bills.dart';
import '../core/cap_rule.dart';
import '../core/push_body.dart';
import '../core/time.dart';

final dbProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final authStoreProvider = Provider<AuthStore>((ref) => AuthStore());

/// expired: the server no longer accepts the sign-in. Everything on the phone keeps working; only sync waits.
enum AuthStatus { unknown, signedOut, signedIn, expired }

class AuthController extends Notifier<AuthStatus> {
  @override
  AuthStatus build() {
    _init();
    return AuthStatus.unknown;
  }

  Future<void> _init() async {
    final t = await ref.read(authStoreProvider).load();
    state = t == null ? AuthStatus.signedOut : AuthStatus.signedIn;
  }

  Future<void> login(String password, {String? code}) async {
    final token = await ref.read(apiProvider).login(password, code: code);
    await ref.read(authStoreProvider).save(token);
    state = AuthStatus.signedIn;
  }

  Future<void> logout() async {
    await ref.read(authStoreProvider).clear();
    state = AuthStatus.signedOut;
  }

  /// The server turned the sign-in down.
  void expire() {
    if (state == AuthStatus.signedIn) state = AuthStatus.expired;
  }
}

final authProvider = NotifierProvider<AuthController, AuthStatus>(AuthController.new);

final apiProvider = Provider<ApiClient>((ref) {
  return ApiClient(ref.read(authStoreProvider), onUnauthorized: () => ref.read(authProvider.notifier).expire());
});

final scanServiceProvider = Provider<ScanService>((ref) => ScanService(ref.read(apiProvider)));

// ---- sync ----

class SyncState {
  const SyncState({this.running = false, this.lastSyncAt, this.error});
  final bool running;
  final DateTime? lastSyncAt;
  final String? error;
  SyncState copyWith({bool? running, DateTime? lastSyncAt, String? error, bool clearError = false}) =>
      SyncState(running: running ?? this.running, lastSyncAt: lastSyncAt ?? this.lastSyncAt, error: clearError ? null : (error ?? this.error));
}

class SyncController extends Notifier<SyncState> {
  bool _busy = false;
  bool _again = false;

  @override
  SyncState build() {
    final sub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none) && ref.read(authProvider) == AuthStatus.signedIn) run();
    });
    ref.onDispose(sub.cancel);
    return const SyncState();
  }

  /// Nothing is left to show it to when the app closed in the middle of a sync.
  void _show(SyncState Function() next) {
    if (ref.mounted) state = next();
  }

  /// Push local changes, then pull. Safe to call often; overlapping calls are merged.
  Future<void> run() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    state = state.copyWith(running: true, clearError: true);
    try {
      do {
        _again = false;
        await _pushAll();
        await _pull();
        if (await postDueRecurring(ref.read(dbProvider)) > 0) _again = true; // push what was just posted
      } while (_again && ref.mounted);
      _show(() => state.copyWith(running: false, lastSyncAt: DateTime.now(), clearError: true));
    } on ApiException catch (e) {
      _show(() => state.copyWith(running: false, error: e.status == 401 ? 'Sign in to sync' : e.isNetwork ? 'Offline' : (e.isTemporary ? 'Server is busy, will try again' : e.message)));
    } catch (e) {
      _show(() => state.copyWith(running: false, error: 'Sync failed'));
    } finally {
      _busy = false;
    }
    _namePlaces();
  }

  bool _naming = false;

  /// Looks up place names after a sync, on its own, so slow lookups never hold up your entries.
  Future<void> _namePlaces() async {
    if (_naming || !ref.mounted) return;
    _naming = true;
    try {
      if (await fillMissingPlaces(ref.read(dbProvider)) > 0 && ref.mounted) run(); // send the names just found
    } catch (_) {
      // the app closed, or the database did: next time
    } finally {
      _naming = false;
    }
  }

  Future<void> _pushAll() async {
    final db = ref.read(dbProvider);
    final api = ref.read(apiProvider);
    ApiException? trouble; // one change the server choked on must not hold up the rest; two in a row and it is the server
    for (final op in await db.opsToSend()) {
      try {
        if (op.entityId.startsWith(AppDatabase.photoOpPrefix)) {
          final id = op.entityId.substring(AppDatabase.photoOpPrefix.length);
          if (op.op == 'delete') {
            await api.deleteReceipt(id);
          } else if (await db.hasPending(id)) {
            continue; // its entry has not gone up (or was refused): the photo waits for it without asking the server each time
          } else {
            final bytes = await photoBytes(id);
            final entry = await db.getTxn(id);
            if (bytes != null && entry != null && entry.deletedAt == null) {
              try {
                await api.putReceipt(id, bytes);
              } on ApiException catch (e) {
                if (e.status != 404) rethrow;
                await db.requeue(entry); // the server does not have the entry after all: send it, then the photo
                _again = true;
                continue;
              }
            }
          }
        } else if (op.entityId.startsWith(AppDatabase.billOpPrefix)) {
          final id = op.entityId.substring(AppDatabase.billOpPrefix.length);
          if (op.op == 'delete') {
            await api.deleteBill(id);
          } else {
            final b = await db.getBill(id);
            if (b != null) {
              await api.putBill(id, {'name': clip(b.name, 120), 'kind': b.kind, 'due_date': b.dueDate, 'amount_cents': b.amountCents, 'paid_at': b.paidAt});
            }
          }
        } else if (op.entityId.startsWith(AppDatabase.recurringOpPrefix)) {
          final id = op.entityId.substring(AppDatabase.recurringOpPrefix.length);
          if (op.op == 'delete') {
            await api.deleteRecurring(id);
          } else {
            final r = await db.getRecurring(id);
            if (r != null) {
              await api.putRecurring(id, {
                'title': clip(r.title, 120),
                'direction': r.direction,
                'amount_cents': r.amountCents,
                'category_id': r.categoryId,
                'payment_type': r.paymentType,
                'payment_method': clipOrNull(r.paymentMethod, 40),
                'day_of_month': r.dayOfMonth,
                'counts_toward_cap': r.countsTowardCap ? 1 : 0,
                'active': r.active ? 1 : 0,
                'last_posted': r.lastPosted,
              });
            }
          }
        } else if (op.op == 'delete') {
          await api.deleteTransaction(op.entityId);
        } else {
          final t = await db.getTxn(op.entityId);
          if (t != null) await api.putTransaction(t.id, txnBody(await db.withKnownCategory(t), await db.getItems(t.id)));
        }
        await db.clearOp(op.seq);
      } on ApiException catch (e) {
        if (e.status >= 500 && trouble == null) {
          trouble = e;
          continue;
        }
        if (e.isTemporary || e.status == 401) rethrow; // try again later
        // The server says this change is invalid. It is set aside with the reason, so it does not block what is behind it
        // and is not forgotten: Settings > Sync shows it until it goes through.
        await db.rejectOp(op.seq, e.message);
      }
    }
    if (trouble != null) throw trouble;
  }

  /// Once per install: compares every entry on this phone with the server's list and sends the ones it is missing or has
  /// an older copy of. Older versions could lose a refused entry without a trace.
  Future<void> _reconcile(List<dynamic> all) async {
    final db = ref.read(dbProvider);
    if (all.length < 5000) {
      final onServer = {for (final r in all) (r as Map)['id'] as String: r['updated_at'] as String};
      for (final t in await db.allTxns()) {
        final at = onServer[t.id];
        final missing = at == null ? t.deletedAt == null : t.updatedAt.compareTo(at) > 0;
        if (!missing || await db.hasPending(t.id)) continue;
        await db.requeue(t);
        _again = true;
      }
    }
    await db.setKv('meta.reconciled', '1');
  }

  Future<void> _pull() async {
    final db = ref.read(dbProvider);
    final api = ref.read(apiProvider);

    // Overlap the cursor by a minute: re-applying a row is harmless, missing one is not.
    final cursor = await db.getKv('meta.pull_cursor');
    final since = cursor == null ? null : DateTime.parse(cursor).subtract(const Duration(minutes: 1)).toUtc().toIso8601String();
    final checkAll = await db.getKv('meta.reconciled') == null;
    final all = await api.syncAll(since: checkAll ? null : since, ledgerAt: await ledgerStamp(db));

    await refreshCategories(api, db, all?['categories'] as List<dynamic>?);
    try {
      await refreshPaymentMethods(api, db, all?['payment_methods'] as List<dynamic>?);
    } on ApiException catch (e) {
      if (e.status != 404) rethrow; // an older server without payment methods: the five types are used
    }
    if (await addWaitingCards(db, api)) await refreshPaymentMethods(api, db);
    final settings = all?['settings'] as Map<String, dynamic>? ?? await api.settings();
    for (final e in settings.entries) {
      if (await db.getKv('setting.${e.key}') != '${e.value}') await db.setKv('setting.${e.key}', '${e.value}');
    }
    final remote = all?['transactions'] as List<dynamic>? ?? await api.transactionsSince(checkAll ? null : since);
    var newest = cursor;
    for (final r in remote) {
      final m = r as Map<String, dynamic>;
      final id = m['id'] as String;
      final updatedAt = m['updated_at'] as String;
      if (newest == null || updatedAt.compareTo(newest) > 0) newest = updatedAt;
      if (await db.hasPending(id)) continue; // a local edit is waiting; the server will sort out the winner
      final local = await db.getTxn(id);
      if (local != null && local.updatedAt.compareTo(updatedAt) >= 0) continue;
      final capFlag = m['counts_toward_cap'];
      await db.saveTxnFromServer(
        TxnsCompanion(
          id: Value(id),
          spentAt: Value(m['spent_at'] as String),
          merchant: Value(m['merchant'] as String),
          amountCents: Value(m['amount_cents'] as int),
          receiptTotalCents: Value(m['receipt_total_cents'] as int?),
          taxCents: Value((m['tax_cents'] ?? 0) as int),
          direction: Value(m['direction'] as String),
          categoryId: Value(m['category_id'] as int),
          paymentType: Value(m['payment_type'] as String),
          paymentMethod: Value(m['payment_method'] as String?),
          countsTowardCap: Value(capFlag == true || capFlag == 1),
          note: Value(m['note'] as String?),
          source: Value(m['source'] as String),
          reference: Value(m['reference'] as String?),
          confidence: Value((m['confidence'] as num?)?.toDouble()),
          createdAt: Value(m['created_at'] as String),
          updatedAt: Value(updatedAt),
          deletedAt: Value(m['deleted_at'] as String?),
          lat: Value((m['lat'] as num?)?.toDouble()),
          lng: Value((m['lng'] as num?)?.toDouble()),
          place: Value(m['place'] as String?),
        ),
        [
          for (final i in (m['items'] as List<dynamic>? ?? const []))
            TxnItemsCompanion.insert(id: (i as Map)['id'] as String, txnId: id, name: i['name'] as String, priceCents: i['price_cents'] as int, included: Value(i['included'] == true || i['included'] == 1)),
        ],
      );
    }
    if (checkAll) await _reconcile(remote);
    final remoteBills = all?['bills'] as List<dynamic>? ?? await api.bills();
    final billIds = <String>{};
    final haveBills = {for (final b in await db.getBills()) b.id: b};
    for (final raw in remoteBills) {
      final b = raw as Map<String, dynamic>;
      final id = b['id'] as String;
      billIds.add(id);
      if (await db.hasPending('${AppDatabase.billOpPrefix}$id')) continue;
      final bill = Bill(id: id, name: b['name'] as String, kind: b['kind'] as String, dueDate: b['due_date'] as String, amountCents: b['amount_cents'] as int, paidAt: b['paid_at'] as String?);
      if (haveBills[id] != bill) await db.saveBillFromServer(bill.toCompanion(false));
    }
    await db.removeBillsNotIn(billIds);

    final remoteRecurring = all?['recurring'] as List<dynamic>? ?? await api.recurring();
    final recurringIds = <String>{};
    final haveRecurring = {for (final r in await db.getRecurringAll()) r.id: r};
    for (final raw in remoteRecurring) {
      final r = raw as Map<String, dynamic>;
      final id = r['id'] as String;
      recurringIds.add(id);
      if (await db.hasPending('${AppDatabase.recurringOpPrefix}$id')) continue;
      final item = RecurringItem(
        id: id,
        title: r['title'] as String,
        direction: r['direction'] as String,
        amountCents: r['amount_cents'] as int,
        categoryId: r['category_id'] as int,
        paymentType: r['payment_type'] as String,
        paymentMethod: r['payment_method'] as String?,
        dayOfMonth: r['day_of_month'] as int,
        countsTowardCap: r['counts_toward_cap'] == true || r['counts_toward_cap'] == 1,
        active: r['active'] == true || r['active'] == 1,
        lastPosted: r['last_posted'] as String?,
      );
      if (haveRecurring[id] != item) await db.saveRecurringFromServer(item.toCompanion(false));
    }
    await db.removeRecurringNotIn(recurringIds);
    try {
      await syncLedger(db, api, remote: all?['ledger'] as Map<String, dynamic>?);
    } on ApiException catch (e) {
      if (e.status != 404) rethrow; // an older server without the friends ledger: nothing to sync
    }
    try {
      if (await syncAppState(db, api, remote: all?['state'] as Map<String, dynamic>?)) ref.read(sweepTickProvider.notifier).state++; // goal, sweeps, shop rules, cards or switches came in from the server
    } on ApiException catch (e) {
      if (e.status != 404) rethrow; // an older server without app state
    }
    if (newest != null) await db.setKv('meta.pull_cursor', newest);
    await db.setKv('meta.last_sync', nowIso());
  }
}

final syncProvider = NotifierProvider<SyncController, SyncState>(SyncController.new);

// ---- data streams for the UI ----
final txnsProvider = StreamProvider<List<Txn>>((ref) => ref.watch(dbProvider).watchTxns());
final recentTxnsProvider = StreamProvider<List<Txn>>((ref) => ref.watch(dbProvider).watchTxns(limit: 6));
final txnProvider = StreamProvider.family<Txn?, String>((ref, id) => ref.watch(dbProvider).watchTxn(id));
final itemsProvider = StreamProvider.family<List<TxnItem>, String>((ref, id) => ref.watch(dbProvider).watchItems(id));
final categoriesProvider = StreamProvider<List<Cat>>((ref) => ref.watch(dbProvider).watchCategories());

/// Fetches the category list from the server and replaces the local copy.
/// A server from before custom categories sends no cap_default, so Bills is assumed to be the only one outside the cap.
/// [rows] when they are already here. Nothing is written when nothing changed: every write wakes up all that watches.
Future<void> refreshCategories(ApiClient api, AppDatabase db, [List<dynamic>? rows]) async {
  final next = [
    for (final c in rows ?? await api.categories())
      Cat(
        id: (c as Map)['id'] as int,
        name: c['name'] as String,
        kind: c['kind'] as String,
        sortOrder: (c['sort_order'] ?? 0) as int,
        capDefault: c['cap_default'] == null ? c['name'] != 'Bills' : (c['cap_default'] == 1 || c['cap_default'] == true),
      ),
  ];
  if (setEquals((await db.getCategories()).toSet(), next.toSet())) return;
  await db.replaceCategories([for (final c in next) c.toCompanion(false)]);
}

/// Fetches your payment methods from the server and replaces the local copy.
Future<void> refreshPaymentMethods(ApiClient api, AppDatabase db, [List<dynamic>? rows]) async {
  final next = [
    for (final r in rows ?? await api.paymentMethods())
      PayMethod(
        id: (r as Map)['id'] as int,
        name: r['name'] as String,
        type: r['type'] as String,
        sortOrder: (r['sort_order'] ?? 0) as int,
        bank: r['bank'] as String?,
        last4: r['last4'] as String?,
        color: r['color'] as String?,
        walletName: r['wallet_name'] as String?,
      ),
  ];
  if (setEquals((await db.getPaymentMethods()).toSet(), next.toSet())) return;
  await db.replacePaymentMethods([for (final m in next) m.toCompanion(false)]);
}

/// Changes an account on the server, and gives this phone's entries its new name when it has one.
Future<void> changeAccount(ApiClient api, AppDatabase db, PayMethod account, Map<String, dynamic> body) async {
  final at = await api.putPaymentMethod(account.id, body);
  if (at != null) await db.renameAccount(account.name, body['name'] as String, at);
}

/// Your accounts as a plain list, for screens.
final accountsProvider = Provider<List<PayMethod>>((ref) => ref.watch(paymentMethodsProvider).asData?.value ?? builtInMethods);

/// What each account comes to: this month (true) or all time (false).
final accountTotalsProvider = Provider.family<List<AccountTotal>, bool>((ref, month) => accountTotals(
      ref.watch(spendingProvider),
      ref.watch(accountsProvider),
      month: month,
      today: ref.watch(todayProvider),
    ));

/// Your accounts, or the five built-in types until the server has sent its list.
final paymentMethodsProvider = StreamProvider<List<PayMethod>>((ref) => ref.watch(dbProvider).watchPaymentMethods().map((l) => l.isEmpty ? builtInMethods : l));

const builtInMethods = [
  PayMethod(id: -1, name: 'E-wallet', type: 'ewallet', sortOrder: 1),
  PayMethod(id: -2, name: 'Debit', type: 'debit', sortOrder: 2),
  PayMethod(id: -3, name: 'Credit card', type: 'credit_card', sortOrder: 3),
  PayMethod(id: -4, name: 'Cash', type: 'cash', sortOrder: 4),
  PayMethod(id: -5, name: 'SPayLater', type: 'spaylater', sortOrder: 5),
];

/// Keeps the cap rule (core/cap_rule.dart) in step with the categories: which ones stay out of the weekly cap.
final capRuleProvider = Provider<void>((ref) {
  ref.listen(categoriesProvider, (_, next) {
    final cats = next.asData?.value;
    if (cats != null && cats.isNotEmpty) setCapOff(cats.where((c) => c.kind == 'spend' && !c.capDefault).map((c) => c.name));
  }, fireImmediately: true);
});
final capCentsProvider = StreamProvider<int>((ref) => ref.watch(dbProvider).watchCapCents());
final pendingCountProvider = StreamProvider<int>((ref) => ref.watch(dbProvider).watchPendingCount());
final rejectedProvider = StreamProvider<List<PendingOp>>((ref) => ref.watch(dbProvider).watchRejected());
/// Starts reminders. Read it once from Home; it then rebuilds the schedule whenever bills, spending or the cap change.
final notificationsProvider = Provider<NotificationService>((ref) {
  final svc = NotificationService(ref.read(dbProvider));
  if (kIsWeb) return svc; // the phone does the reminding
  Timer? debounce;
  void queue() {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 800), () => svc.refresh().catchError((_) {}));
  }

  svc.init().then((_) async {
    final db = ref.read(dbProvider);
    if (await db.getKv('meta.asked_notifications') == null) {
      await db.setKv('meta.asked_notifications', '1');
      await svc.requestPermission();
    }
    queue();
  }).catchError((_) {});
  ref.listen(billBookProvider, (_, _) => queue());
  ref.listen(weekSpentProvider, (_, _) => queue());
  ref.listen(capCentsProvider, (_, _) => queue());
  ref.listen(recentTxnsProvider, (_, _) => queue()); // income and SPayLater entries also count as "logged today"
  ref.onDispose(() => debounce?.cancel());
  return svc;
});

final recurringProvider = StreamProvider<List<RecurringItem>>((ref) => ref.watch(dbProvider).watchRecurring());
final billsProvider = StreamProvider<List<Bill>>((ref) => ref.watch(dbProvider).watchBills());
final _billKvProvider = StreamProvider<Map<String, String>>((ref) => ref.watch(dbProvider).watchKvPrefixes(billPrefixes).distinct(mapEquals));

/// Bills, statements and instalments as they stand today.
final billBookProvider = Provider<BillBook>((ref) => BillBook(
      txns: ref.watch(txnsProvider).asData?.value ?? const [],
      bills: ref.watch(billsProvider).asData?.value ?? const [],
      accounts: ref.watch(accountsProvider),
      kv: ref.watch(_billKvProvider).asData?.value ?? const {},
      today: ref.watch(todayProvider),
    ));

/// Purchases on instalments, which count through their payments.
final plannedProvider = Provider<Set<String>>((ref) => plannedIds(ref.watch(billsProvider).asData?.value ?? const []));

/// The entries that totals are made of: all but the purchases on instalments.
final spendingProvider = Provider<List<Txn>>((ref) {
  final planned = ref.watch(plannedProvider);
  return [for (final t in ref.watch(txnsProvider).asData?.value ?? const <Txn>[]) if (!planned.contains(t.id)) t];
});
final weekDailyProvider = StreamProvider<Map<String, int>>((ref) {
  final today = ref.watch(todayProvider);
  return ref.watch(dbProvider).watchDailyCapSpent(mondayOf(today), addDays(mondayOf(today), 6));
});
final weekSpentProvider = StreamProvider<int>((ref) {
  final today = ref.watch(todayProvider); // a new week starts from zero even if the app was never closed
  return ref.watch(dbProvider).watchCapSpent(mondayOf(today), addDays(mondayOf(today), 6));
});


