import 'dart:io';

import 'package:cukup/core/app_state.dart';
import 'package:cukup/core/csv.dart';
import 'package:cukup/core/pay_types.dart';
import 'package:cukup/core/txn_filter.dart';
import 'package:cukup/data/db.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Txn t(String shop, {String pay = 'credit_card', String? method, String? note}) => Txn(
      id: 'id-$shop',
      spentAt: '2026-12-01',
      merchant: shop,
      amountCents: 1000,
      taxCents: 0,
      direction: 'spend',
      categoryId: 1,
      paymentType: pay,
      paymentMethod: method,
      countsTowardCap: true,
      note: note,
      source: 'quick',
      createdAt: '2026-12-01T00:00:00.000Z',
      updatedAt: '2026-12-01T00:00:00.000Z',
    );

void main() {
  test('how an entry was paid: the method name, else its type', () {
    expect(paidWith('credit_card', 'AmBank Visa'), 'AmBank Visa');
    expect(paidWith('credit_card', null), 'Credit card');
    expect(paidWith('ewallet', '  '), 'E-wallet');
    expect(paidWith('mystery', null), 'mystery');
  });

  test('Activity filters by your method name or by type, and searches the description', () {
    final all = [t('Shell', method: 'AmBank Visa'), t('KFC', method: 'Maybank Visa'), t('Mixue', pay: 'ewallet', note: 'Dinner with Wen Bin')];
    List<String> shops(TxnFilter f) => applyFilter(all, f, today: '2026-12-02').map((x) => x.merchant).toList();
    expect(shops(const TxnFilter(paymentType: 'ambank visa')), ['Shell']);
    expect(shops(const TxnFilter(paymentType: 'credit_card')), ['Shell', 'KFC']); // the type still works
    expect(shops(const TxnFilter(paymentType: 'E-wallet')), ['Mixue']); // older entries without a method match by type label
    expect(shops(const TxnFilter(query: 'wen bin')), ['Mixue']);
  });

  test('CSV has the method and the description', () {
    final csv = buildCsv([t('Shell', method: 'AmBank Visa', note: 'Petrol, full tank')], {1: 'Transport'});
    expect(csv.split('\r\n').first, 'date,merchant,type,category,amount_rm,payment,payment_method,counts_toward_cap,description,source');
    expect(csv, contains(',credit_card,AmBank Visa,yes,"Petrol, full tank",quick'));
  });

  test('the payment method last used at a shop syncs with the other settings', () {
    expect(isSynced('paymethod.shell'), isTrue);
  });

  test('a phone on the old database (version 4) upgrades and keeps its entries', () async {
    final dir = await Directory.systemTemp.createTemp('cukup-mig');
    final file = File('${dir.path}/old.sqlite');
    try {
      // Build a version 5 database, then turn it back into version 4 by hand.
      var db = AppDatabase.forTesting(NativeDatabase(file));
      await db.saveTxn(
        TxnsCompanion.insert(id: 'old-1', spentAt: '2026-11-01', merchant: 'Kopitiam', amountCents: 980, categoryId: 1, paymentType: 'ewallet', createdAt: '2026-11-01T00:00:00.000Z', updatedAt: '2026-11-01T00:00:00.000Z', note: const Value('Lunch')),
        const [],
      );
      await db.customStatement('DROP TABLE payment_methods');
      await db.customStatement('ALTER TABLE txns DROP COLUMN payment_method');
      await db.customStatement('ALTER TABLE recurring_items DROP COLUMN payment_method');
      for (final c in ['lat', 'lng', 'place']) {
        await db.customStatement('ALTER TABLE txns DROP COLUMN $c'); // added in version 6
      }
      await db.customStatement('ALTER TABLE pending_ops DROP COLUMN rejected'); // added in version 7
      await db.customStatement('PRAGMA user_version = 4'); // the version 8 columns went with the payment_methods table
      await db.close();

      // Opening it again runs the upgrade.
      db = AppDatabase.forTesting(NativeDatabase(file));
      final old = await db.getTxn('old-1');
      expect(old!.merchant, 'Kopitiam');
      expect(old.note, 'Lunch');
      expect(old.paymentMethod, isNull);
      await db.replacePaymentMethods([PaymentMethodsCompanion.insert(id: const Value(1), name: 'AmBank Visa', type: 'credit_card')]);
      expect((await db.watchPaymentMethods().first).single.name, 'AmBank Visa');
      await db.saveTxn(
        TxnsCompanion.insert(id: 'new-1', spentAt: '2026-12-01', merchant: 'Shell', amountCents: 5000, categoryId: 1, paymentType: 'credit_card', paymentMethod: const Value('AmBank Visa'), createdAt: '2026-12-01T00:00:00.000Z', updatedAt: '2026-12-01T00:00:00.000Z'),
        const [],
      );
      expect((await db.getTxn('new-1'))!.paymentMethod, 'AmBank Visa');
      await db.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
