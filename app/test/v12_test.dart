import 'dart:io';

import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/location.dart' show mapsLink;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an older Quick add split is rebuilt from what friends owe', () {
    final debts = [
      Debt(id: 'a', friendId: 'amy', date: '2026-12-01', title: 'Nasi lemak', cents: 600, items: const ['even split'], txnId: 't1'),
      Debt(id: 'b', friendId: 'ben', date: '2026-12-01', title: 'Nasi lemak', cents: 600, items: const ['even split'], txnId: 't1'),
    ];
    final s = splitFromDebts(debts, 600);
    expect(s.friends, {'amy', 'ben'});
    expect(s.totalCents, 1800);
  });

  const pay = '{"k":"pay","id":"n1","t":1764547200000,"app":"TNG eWallet","kind":"wallet","title":"Payment","text":"RM 12.00","cents":1200,"shop":"Kopitiam"}';

  test('a detected payment picks up where the phone was', () {
    final inbox = readInbox('$pay\n{"k":"loc","id":"n1","t":1764547203000,"lat":3.0738,"lng":101.5183,"acc":12.5}\n', const {});
    expect(inbox.pending.single.lat, 3.0738);
    expect(inbox.pending.single.lng, 101.5183);
    expect(inbox.located, isEmpty);
  });

  test('a position that arrives after Save is offered to the saved entry', () {
    final inbox = readInbox('$pay\n{"k":"loc","id":"n1","t":1764547203000,"lat":3.0738,"lng":101.5183}\n', {'n1'});
    expect(inbox.pending, isEmpty);
    expect(inbox.located.single.txnId, 'det-n1');
  });

  test('nonsense positions are ignored', () {
    final inbox = readInbox('$pay\n{"k":"loc","id":"n1","t":1,"lat":0,"lng":0}\n{"k":"loc","id":"n1","t":2,"lat":95,"lng":10}\n', const {});
    expect(inbox.pending.single.lat, isNull);
  });

  test('Open in Maps points at the spot', () {
    expect(mapsLink(3.0738, 101.5183).toString(), 'https://www.google.com/maps/search/?api=1&query=3.073800,101.518300');
  });

  test('a receipt photo waits in the sync queue under its own key', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.queuePhoto('t1', 'put');
    await db.queuePhoto('t1', 'delete'); // the newer one wins
    final ops = await db.pendingOpsInOrder();
    expect(ops.single.entityId, 'img:t1');
    expect(ops.single.op, 'delete');
    await db.close();
  });

  test('entries with a position but no place name are found for lookup', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    TxnsCompanion row(String id, {double? lat, String? place}) => TxnsCompanion.insert(
        id: id, spentAt: '2026-12-01', merchant: id, amountCents: 100, categoryId: 1, paymentType: 'ewallet', createdAt: '2026-12-01T00:00:00.000Z', updatedAt: '2026-12-01T00:00:00.000Z',
        lat: Value(lat), lng: Value(lat == null ? null : 101.5), place: Value(place));
    await db.saveTxn(row('none'), const []);
    await db.saveTxn(row('named', lat: 3.1, place: 'Jalan Reko, Kajang'), const []);
    await db.saveTxn(row('unnamed', lat: 3.1), const []);
    expect([for (final t in await db.txnsWithoutPlace(8)) t.id], ['unnamed']);
    await db.close();
  });

  test('a phone on version 6 (2.0.0 to 2.1.2) upgrades with entries still waiting to sync', () async {
    final dir = await Directory.systemTemp.createTemp('cukup-mig7');
    final file = File('${dir.path}/old.sqlite');
    try {
      var db = AppDatabase.forTesting(NativeDatabase(file));
      await db.saveTxn(
        TxnsCompanion.insert(id: 'wait-1', spentAt: '2026-12-20', merchant: 'Kopitiam', amountCents: 980, categoryId: 1, paymentType: 'ewallet', createdAt: '2026-12-20T00:00:00.000Z', updatedAt: '2026-12-20T00:00:00.000Z', lat: const Value(3.07)),
        const [],
      );
      await db.queuePhoto('wait-1', 'put');
      await db.customStatement('ALTER TABLE pending_ops DROP COLUMN rejected');
      for (final c in ['bank', 'last4', 'color', 'wallet_name']) {
        await db.customStatement('ALTER TABLE payment_methods DROP COLUMN $c'); // added in version 8
      }
      await db.customStatement('PRAGMA user_version = 6');
      await db.close();

      db = AppDatabase.forTesting(NativeDatabase(file));
      expect((await db.getTxn('wait-1'))!.lat, 3.07);
      final ops = await db.opsToSend();
      expect([for (final o in ops) o.entityId], ['wait-1', 'img:wait-1']);
      expect(ops.every((o) => o.rejected == null), isTrue);
      await db.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('a phone on the version 5 database upgrades and keeps its entries', () async {
    final dir = await Directory.systemTemp.createTemp('cukup-mig6');
    final file = File('${dir.path}/old.sqlite');
    try {
      var db = AppDatabase.forTesting(NativeDatabase(file));
      await db.saveTxn(
        TxnsCompanion.insert(id: 'old-1', spentAt: '2026-11-20', merchant: 'Kopitiam', amountCents: 980, categoryId: 1, paymentType: 'ewallet', createdAt: '2026-11-20T00:00:00.000Z', updatedAt: '2026-11-20T00:00:00.000Z'),
        const [],
      );
      await db.customStatement('ALTER TABLE txns DROP COLUMN lat');
      await db.customStatement('ALTER TABLE txns DROP COLUMN lng');
      await db.customStatement('ALTER TABLE txns DROP COLUMN place');
      await db.customStatement('ALTER TABLE pending_ops DROP COLUMN rejected'); // added in version 7
      for (final c in ['bank', 'last4', 'color', 'wallet_name']) {
        await db.customStatement('ALTER TABLE payment_methods DROP COLUMN $c'); // added in version 8
      }
      await db.customStatement('PRAGMA user_version = 5');
      await db.close();

      db = AppDatabase.forTesting(NativeDatabase(file));
      final old = await db.getTxn('old-1');
      expect(old!.merchant, 'Kopitiam');
      expect(old.lat, isNull);
      await db.saveTxn(old.toCompanion(true).copyWith(lat: const Value(3.07), lng: const Value(101.51), place: const Value('Kajang')), const []);
      expect((await db.getTxn('old-1'))!.place, 'Kajang');
      await db.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
