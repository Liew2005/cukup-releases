import 'dart:convert';
import 'dart:io';

import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/carry.dart';
import 'package:cukup/core/push_body.dart';
import 'package:cukup/data/api.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/location.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/data/today.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server kept in memory. [refuse] decides which entries it turns away, and with what.
class FakeApi extends ApiClient {
  FakeApi() : super(AuthStore(), onUnauthorized: () {});
  final entries = <String, Map<String, dynamic>>{};
  ApiException? Function(String id, Map<String, dynamic> body)? refuse;
  List<Map<String, dynamic>> cats = [
    {'id': 1, 'name': 'Food', 'kind': 'spend', 'sort_order': 1, 'cap_default': 1},
    {'id': 2, 'name': 'Bills', 'kind': 'spend', 'sort_order': 2, 'cap_default': 0},
    {'id': 3, 'name': 'Gifts', 'kind': 'spend', 'sort_order': 3, 'cap_default': 0},
    {'id': 9, 'name': 'Other', 'kind': 'spend', 'sort_order': 9, 'cap_default': 1},
  ];
  String? ledgerDoc, ledgerAt;
  bool combined = true; // false: a server from before the one-answer sync
  int answers = 0;
  @override
  Future<Map<String, dynamic>?> syncAll({String? since, String? ledgerAt}) async {
    answers++;
    if (!combined) return null;
    final same = ledgerAt != null && ledgerAt == this.ledgerAt;
    return {
      'categories': cats,
      'payment_methods': <dynamic>[],
      'settings': await settings(),
      'transactions': await transactionsSince(since),
      'bills': <dynamic>[],
      'recurring': <dynamic>[],
      'ledger': {'doc': same ? null : ledgerDoc, 'updated_at': this.ledgerAt, 'same': same},
      'state': {'doc': null, 'updated_at': null},
    };
  }

  Future<void> Function()? duringLedgerPut;

  @override
  Future<List<dynamic>> categories() async => cats;
  @override
  Future<List<dynamic>> paymentMethods() async => [];
  @override
  Future<Map<String, dynamic>> settings() async => {'weekly_cap_cents': '25000'};
  @override
  Future<List<dynamic>> transactionsSince(String? since) async => [
        for (final e in entries.entries)
          if (since == null || (e.value['updated_at'] as String).compareTo(since) > 0) {...e.value, 'id': e.key},
      ];
  @override
  Future<List<dynamic>> bills() async => [];
  @override
  Future<List<dynamic>> recurring() async => [];
  @override
  Future<Map<String, dynamic>> appState() async => {'doc': null, 'updated_at': null};
  @override
  Future<void> putAppState(String doc, String updatedAt) async {}
  @override
  Future<Map<String, dynamic>> ledger() async => {'doc': ledgerDoc, 'updated_at': ledgerAt};
  @override
  Future<Map<String, dynamic>> putLedger(String doc, String updatedAt, {String? onTopOf}) async {
    final hook = duringLedgerPut;
    duringLedgerPut = null;
    if (hook != null) await hook();
    if (ledgerAt != null && ledgerAt != onTopOf) return {'stored': false, 'doc': ledgerDoc, 'updated_at': ledgerAt};
    ledgerDoc = doc;
    ledgerAt = updatedAt;
    return {'stored': true, 'updated_at': updatedAt};
  }

  @override
  Future<void> putTransaction(String id, Map<String, dynamic> body) async {
    final no = refuse?.call(id, body);
    if (no != null) throw no;
    entries[id] = body;
  }

  @override
  Future<void> deleteTransaction(String id) async => entries[id]?['deleted_at'] = '2026-12-23T00:00:00.000Z';
}

class QuietSync extends SyncController {
  @override
  SyncState build() => const SyncState(); // no connectivity plugin in tests
}

class FakeToday extends TodayController {
  String date = '2026-12-27';
  @override
  String now() => date;
}

TxnsCompanion entry(String id, {int cat = 1, int cents = 1000, String merchant = 'Kopitiam', int? total}) => TxnsCompanion.insert(
      id: id,
      spentAt: '2026-12-22',
      merchant: merchant,
      amountCents: cents,
      categoryId: cat,
      paymentType: 'ewallet',
      receiptTotalCents: Value(total),
      createdAt: '2026-12-22T01:00:00.000Z',
      updatedAt: '2026-12-22T01:00:00.000Z',
    );

(ProviderContainer, AppDatabase, FakeApi) boot() {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final api = FakeApi();
  final c = ProviderContainer(overrides: [
    dbProvider.overrideWithValue(db),
    apiProvider.overrideWithValue(api),
    syncProvider.overrideWith(QuietSync.new),
  ]);
  addTearDown(() async {
    c.dispose();
    await db.close();
  });
  return (c, db, api);
}

Future<void> loadCats(AppDatabase db, FakeApi api) => refreshCategories(api, db);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('entries', () {
    test('a refused entry stays in the queue and the sync says so; the ones behind it still go up', () async {
      final (c, db, api) = boot();
      await loadCats(db, api);
      await db.saveTxn(entry('bad-one'), const []);
      await db.saveTxn(entry('good-one'), const []);
      api.refuse = (id, _) => id == 'bad-one' ? ApiException(400, 'invalid_request', 'merchant must be 1 to 120 characters') : null;
      await c.read(syncProvider.notifier).run();
      expect(api.entries.keys, ['good-one']);
      expect((await db.pendingOpsInOrder()).map((o) => o.entityId), ['bad-one'], reason: 'it must not be forgotten');
    });

    test('too many requests is a try-again, not a refusal', () async {
      final (c, db, api) = boot();
      await loadCats(db, api);
      await db.saveTxn(entry('later-one'), const []);
      api.refuse = (_, _) => ApiException(429, 'http_429', 'Request failed (429)');
      await c.read(syncProvider.notifier).run();
      expect((await db.pendingOpsInOrder()).length, 1);
      api.refuse = null;
      await c.read(syncProvider.notifier).run();
      expect(api.entries.keys, ['later-one']);
      expect(await db.pendingOpsInOrder(), isEmpty);
    });

    test('a shop remembered under a deleted category no longer hands that category out', () async {
      final (_, db, api) = boot();
      await loadCats(db, api);
      await db.learnRule('Mr DIY', 3);
      expect(await db.getRule('mr diy'), 3);
      api.cats.removeWhere((x) => x['id'] == 3);
      await loadCats(db, api);
      expect(await db.getRule('mr diy'), isNull);
    });
  });

  group('entries the server would have refused', () {
    test('a discount line, a long name and an edited split are trimmed on their way out, not refused', () async {
      final (_, db, _) = boot();
      await db.saveTxn(entry('t-1', merchant: 'x' * 300, cents: 2000, total: 1500), [
        TxnItemsCompanion.insert(id: 'i-1', txnId: 't-1', name: 'y' * 300, priceCents: 1000),
        TxnItemsCompanion.insert(id: 'i-2', txnId: 't-1', name: 'Discount', priceCents: -200),
      ]);
      final b = txnBody((await db.getTxn('t-1'))!, await db.getItems('t-1'));
      expect((b['merchant'] as String).length, 120);
      expect(b['receipt_total_cents'], 2000);
      final items = b['items'] as List;
      expect(items.length, 1);
      expect((items.first['name'] as String).length, 120);
    });

    test('over 100 rows are added up, and no money goes missing', () async {
      final (_, db, _) = boot();
      await db.saveTxn(entry('t-2'), [for (var i = 0; i < 130; i++) TxnItemsCompanion.insert(id: 'row-$i', txnId: 't-2', name: 'Item $i', priceCents: 10, included: Value(i.isEven))]);
      final items = (txnBody((await db.getTxn('t-2'))!, await db.getItems('t-2')))['items'] as List;
      expect(items.length, 100);
      expect(items.fold<int>(0, (s, i) => s + (i['price_cents'] as int)), 1300);
      expect(items.where((i) => i['included'] == true).fold<int>(0, (s, i) => s + (i['price_cents'] as int)), 650);
      expect({for (final i in items) i['id']}.length, 100);
    });

    test('clip never cuts an emoji in half', () {
      expect(clip('ab😀', 3), 'ab');
      expect(clip('ab😀', 4), 'ab😀');
      expect(clipOrNull('   ', 5), isNull);
    });

    test('an entry whose category was deleted goes up under Other', () async {
      final (c, db, api) = boot();
      await loadCats(db, api);
      await db.saveTxn(entry('orphan', cat: 77), const []);
      await c.read(syncProvider.notifier).run();
      expect(api.entries['orphan']!['category_id'], 9);
      expect((await db.getTxn('orphan'))!.categoryId, 9);
    });

    test('deleting a category moves its shops along', () async {
      final (_, db, api) = boot();
      await loadCats(db, api);
      await db.learnRule('Mr DIY', 3);
      await db.learnRule('KFC', 1);
      await db.moveRules(3, 9);
      expect(await db.getRule('Mr DIY'), 9);
      expect(await db.getRule('KFC'), 1);
    });
  });

  test('entries an older version lost are found and sent, once', () async {
    final (c, db, api) = boot();
    await db.saveTxnFromServer(entry('lost-one'), const []); // on the phone, not in the queue, not on the server
    await c.read(syncProvider.notifier).run();
    expect(api.entries.keys, ['lost-one']);
    api.entries.clear();
    await c.read(syncProvider.notifier).run();
    expect(api.entries, isEmpty, reason: 'the check runs once');
  });

  test('one entry the server chokes on does not hold up the others, and is tried again', () async {
    final (c, db, api) = boot();
    await db.setKv('meta.reconciled', '1');
    await db.saveTxn(entry('choke-1'), const []);
    await db.saveTxn(entry('fine-1'), const []);
    api.refuse = (id, _) => id == 'choke-1' ? ApiException(500, 'internal', 'Something went wrong') : null;
    await c.read(syncProvider.notifier).run();
    expect(api.entries.keys, ['fine-1']);
    expect((await db.opsToSend()).single.entityId, 'choke-1');
    expect(c.read(syncProvider).error, isNotNull);
  });

  for (final combined in [true, false]) {
    test('entries, categories and the ledger come down from ${combined ? 'the one-answer sync' : 'an older server'}', () async {
      final (c, db, api) = boot();
      api.combined = combined;
      api.entries['from-afar'] = {
        'spent_at': '2026-12-20', 'merchant': 'Shell', 'amount_cents': 5000, 'direction': 'spend', 'category_id': 1, 'payment_type': 'debit', 'counts_toward_cap': true,
        'source': 'manual', 'created_at': '2026-12-20T01:00:00.000Z', 'updated_at': '2026-12-20T01:00:00.000Z',
        'items': [{'id': 'it-1', 'name': 'Petrol', 'price_cents': 5000, 'included': true}],
      };
      api.ledgerDoc = (Ledger(friends: [Friend(id: 'f1', name: 'Amy')])).encode();
      api.ledgerAt = '2026-12-20T01:00:00.000Z';
      await c.read(syncProvider.notifier).run();
      expect(c.read(syncProvider).error, isNull);
      expect((await db.getTxn('from-afar'))!.merchant, 'Shell');
      expect((await db.getItems('from-afar')).single.name, 'Petrol');
      expect((await db.getCategories()).length, 4);
      expect((await loadLedger(db)).friends.single.name, 'Amy');
      await c.read(syncProvider.notifier).run(); // "same" ledger the second time: nothing is lost or sent
      expect((await loadLedger(db)).friends.single.name, 'Amy');
      expect(api.ledgerAt, '2026-12-20T01:00:00.000Z');
    });
  }

  test('a spot without a name does not hold back the others, and is given up on', () async {
    final (_, db, _) = boot();
    for (final (id, lat) in [('field', 1.0), ('mall', 2.0), ('cafe', 3.0)]) {
      await db.saveTxn(entry(id).copyWith(lat: Value(lat), lng: const Value(101.5)), const []);
    }
    var asked = 0;
    Future<String?> lookup(double lat, double _) async {
      asked++;
      return lat == 1.0 ? null : 'Place $lat';
    }

    expect(await fillMissingPlaces(db, lookup: lookup), 2);
    expect((await db.txnsWithoutPlace(9)).single.id, 'field');
    expect(asked, 3);
    // offline: nothing answers, and that is not held against anyone
    expect(await fillMissingPlaces(db, lookup: (_, _) async => null), 0);
  });

  test('a location that arrives after Save is added to the entry', () async {
    final (_, db, _) = boot();
    await db.saveTxn(entry('quick-1'), const []);
    var sent = 0;
    await SpotGrab.of(Future.delayed(const Duration(milliseconds: 20), () => const Spot(3.0, 101.0))).addLater(db, 'quick-1', () => sent++);
    expect((await db.getTxn('quick-1'))!.lat, 3.0);
    expect(sent, 1);
  });

  test('changing the cap does not rewrite how past weeks went', () async {
    expect(carryOver(base: 30000, pastSpent: [24000], pastCaps: [20000]).carried, 4000); // over the 200 it was then
    expect(carryOver(base: 30000, pastSpent: [24000]).carried, 0);
  });

  test('phone and website both change the friends list: nothing is lost, and removals stay removed', () async {
    final api = FakeApi();
    AppDatabase device() => AppDatabase.forTesting(NativeDatabase.memory());
    final phone = device(), web = device();
    Future<void> edit(AppDatabase db, void Function(Ledger l) change) async {
      final l = await loadLedger(db);
      change(l);
      await db.setKv('ledger.doc', l.encode());
      await db.setKv('ledger.updated', DateTime.now().toUtc().toIso8601String());
      await db.setKv('ledger.dirty', '1');
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }

    Debt debt(String id, String friend, int cents) => Debt(id: id, friendId: friend, date: '2026-12-20', title: id, cents: cents);
    await edit(phone, (l) => l
      ..friends.addAll([Friend(id: 'amy', name: 'Amy'), Friend(id: 'ben', name: 'Ben')])
      ..debts.addAll([debt('d1', 'amy', 1000), debt('d2', 'ben', 2000)]));
    await syncLedger(phone, api);
    await syncLedger(web, api);
    expect((await loadLedger(web)).totalOwed, 3000);

    await edit(web, (l) => l.debts.add(debt('web', 'amy', 500)));
    await edit(phone, (l) => l
      ..debts.removeWhere((d) => d.id == 'd2')
      ..payments.add(Payment(id: 'p1', friendId: 'amy', date: '2026-12-21', cents: 300)));
    await syncLedger(web, api);
    // another change lands on the server just as the phone sends its own
    api.duringLedgerPut = () async {
      await edit(web, (l) => l.friends.add(Friend(id: 'cat', name: 'Cat')));
      await syncLedger(web, api);
    };
    expect(await syncLedger(phone, api), isTrue);
    await syncLedger(web, api);
    for (final db in [phone, web]) {
      final l = await loadLedger(db);
      expect(l.debts.map((d) => d.id).toSet(), {'d1', 'web'});
      expect(l.payments.single.id, 'p1');
      expect(l.friends.map((f) => f.name).toSet(), {'Amy', 'Ben', 'Cat'});
      expect(await db.getKv('ledger.dirty'), '0');
    }
    expect(await loadLedger(phone).then((l) => l.updatedAt), api.ledgerAt);
    await phone.close();
    await web.close();
  });

  test('a friend removed on one side stays when the other side just gave them a new bill', () {
    final base = Ledger(friends: [Friend(id: 'amy', name: 'Amy')]);
    final merged = mergeLedgers(base, Ledger(), Ledger(friends: [Friend(id: 'amy', name: 'Amy')], debts: [Debt(id: 'd', friendId: 'amy', date: '2026-12-20', title: 'Lunch', cents: 900)]));
    expect((merged.friends.single.name, merged.totalOwed), ('Amy', 900));
  });

  test('signing out of the website leaves nothing behind, and the next sign-in brings it all back', () async {
    final (c, db, api) = boot();
    await db.saveTxn(entry('kept'), const []);
    await c.read(syncProvider.notifier).run();
    await db.wipe();
    expect([await db.allTxns(), await db.getCategories(), await db.pendingOpsInOrder(), await db.kvPrefix('')], everyElement(isEmpty));
    await c.read(syncProvider.notifier).run();
    expect((await db.allTxns()).single.id, 'kept');
    expect(api.entries.keys, ['kept']);
  });

  test('a refused change is shown, and Try again sends it', () async {
    final (c, db, api) = boot();
    await db.setKv('meta.reconciled', '1');
    await db.saveTxn(entry('fix-me'), const []);
    api.refuse = (_, _) => ApiException(400, 'invalid_request', 'no');
    await c.read(syncProvider.notifier).run();
    expect((await db.watchRejected().first).single.rejected, 'no');
    expect(await db.watchPendingCount().first, 0);
    api.refuse = null;
    await db.retryRejected();
    await c.read(syncProvider.notifier).run();
    expect(api.entries.keys, ['fix-me']);
    expect(await db.watchRejected().first, isEmpty);
  });

  test('past entries that count although their category stays out are listed, Bills and repeating ones are not', () async {
    final (_, db, api) = boot();
    await loadCats(db, api);
    await db.saveTxn(entry('gift-1', cat: 3), const []);
    await db.saveTxn(entry('bill-1', cat: 2), const []);
    await db.saveTxn(entry('food-1'), const []);
    expect((await db.capSuspects()).map((t) => t.id), ['gift-1']);
  });

  test('a new week starts from zero when the day changes under an open app', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final day = FakeToday();
    final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db), todayProvider.overrideWith(() => day)]);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await db.saveTxn(entry('sat-1', cents: 5000), const []); // 22 Dec 2026
    c.listen(weekSpentProvider, (_, _) {});
    expect(await c.read(weekSpentProvider.future), 5000);
    day.date = '2026-12-28'; // the Monday after
    day.check();
    expect(await c.read(weekSpentProvider.future), 0);
  });

  test('a friends change made while the last one is being sent still reaches the server', () async {
    final (c, db, api) = boot();
    final ledger = c.read(ledgerProvider.notifier);
    await ledger.reload();
    await ledger.addFriend('Amy');
    api.duringLedgerPut = () async => ledger.addFriend('Ben');
    await syncLedger(db, api);
    await syncLedger(db, api);
    expect(Ledger.decode(api.ledgerDoc).friends.map((f) => f.name), ['Amy', 'Ben']);
  });

  group('detected payments', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cukup-inbox');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      detectedHeadless = true;
    });
    tearDown(() async {
      detectedHeadless = false;
      await dir.delete(recursive: true);
    });

    String line(Map<String, Object> m) => '${jsonEncode(m)}\n';
    final pay = {'k': 'pay', 'id': 'n1', 't': 1766450000000, 'app': 'CIMB', 'kind': 'bank', 'title': 'Alert', 'text': 'RM 12.50 spent', 'cents': 1250};
    Future<void> inbox(List<Map<String, Object>> lines) => File('${dir.path}/detected.jsonl').writeAsString(lines.map(line).join());

    test('Save before categories have loaded keeps the payment waiting', () async {
      final (c, db, api) = boot();
      await inbox([pay]);
      final d = c.read(detectedProvider.notifier);
      await d.refresh(sync: false);
      await d.save(c.read(detectedProvider).single);
      expect(await db.getTxn('det-n1'), isNull);
      await loadCats(db, api);
      await d.refresh(sync: false);
      expect(c.read(detectedProvider).map((x) => x.id), ['n1'], reason: 'nothing was saved, so it must still be asked');
    });

    test('a banner Save before categories have loaded is saved once they have', () async {
      final (c, db, api) = boot();
      await inbox([pay, {'k': 'act', 'id': 'n1', 'a': 'save', 'via': 'banner', 't': 1766450001000}]);
      final d = c.read(detectedProvider.notifier);
      await d.refresh(sync: false);
      expect(await db.getTxn('det-n1'), isNull);
      await loadCats(db, api);
      await d.refresh(sync: false);
      expect(await db.getTxn('det-n1'), isNotNull);
    });

    test('a banner Save keeps a category out of the weekly cap when you set it so', () async {
      final (c, db, api) = boot();
      await loadCats(db, api);
      await db.learnRule('Memory Lane', 3); // Gifts: stays out of the cap
      await inbox([{...pay, 'shop': 'Memory Lane'}, {'k': 'act', 'id': 'n1', 'a': 'save', 'via': 'banner', 't': 1766450001000}]);
      await c.read(detectedProvider.notifier).refresh(sync: false);
      expect((await db.getTxn('det-n1'))!.countsTowardCap, isFalse);
    });

    test('a shop name that arrives late does not wipe the items', () async {
      final (c, db, api) = boot();
      await loadCats(db, api);
      await db.saveTxn(entry('det-n1', merchant: 'CIMB'), [TxnItemsCompanion.insert(id: 'item-1', txnId: 'det-n1', name: 'Nasi lemak', priceCents: 1250)]);
      await db.setKv('detected.done', '["n1"]');
      await inbox([pay, {'k': 'merge', 'id': 'n1', 't': 1766450002000, 'app': 'Google Wallet', 'shop': 'Village Park'}]);
      await c.read(detectedProvider.notifier).refresh(sync: false);
      expect((await db.getTxn('det-n1'))!.merchant, 'Village Park');
      expect((await db.getItems('det-n1')).single.name, 'Nasi lemak');
    });
  });
}
