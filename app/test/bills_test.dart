import 'dart:io';
import 'dart:ui' as ui;

import 'package:cukup/core/accounts.dart';
import 'package:cukup/core/app_state.dart';
import 'package:cukup/core/bills.dart';
import 'package:cukup/core/guards.dart';
import 'package:cukup/core/month_review.dart';
import 'package:cukup/core/pay_hint.dart';
import 'package:cukup/core/pay_notif.dart' show Detected;
import 'package:cukup/core/recurring.dart' as rec show shiftMonth;
import 'package:cukup/core/time.dart';
import 'package:cukup/data/bill_pay.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/features/bills_page.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

class _NoDetected extends DetectedController {
  @override
  List<Detected> build() => const [];
}

const visa = PayMethod(id: 6, name: 'Sample Visa', type: 'credit_card', sortOrder: 1);
const later = PayMethod(id: 5, name: 'SPayLater', type: 'spaylater', sortOrder: 2);
const atome = PayMethod(id: 9, name: 'Atome', type: 'spaylater', sortOrder: 0);
const bank = PayMethod(id: 2, name: 'Maybank', type: 'debit', sortOrder: 3);
const accounts = [visa, later, bank];

Txn txn(String id, String date, int cents, {PayMethod on = visa, int? total, bool cap = true}) => Txn(
    id: id, spentAt: date, merchant: 'Shop $id', amountCents: cents, receiptTotalCents: total, taxCents: 0, direction: 'spend', categoryId: 1, paymentType: on.type, paymentMethod: on.name, countsTowardCap: cap, source: 'quick', createdAt: '${date}T04:00:00.000Z', updatedAt: '${date}T04:00:00.000Z');

BillBook book(String today, {List<Txn> txns = const [], List<Bill> bills = const [], Map<String, String> kv = const {}, List<PayMethod> on = accounts}) => BillBook(txns: txns, bills: bills, accounts: on, kv: kv, today: today);

void main() {
  test('a round runs from the 10th to the 9th, also over New Year', () {
    expect(roundOf('2027-01-09'), '2026-12');
    expect(roundOf('2027-01-10'), '2027-01');
    expect(roundOf('2026-12-31'), '2026-12');
  });

  test('statement cycles: the statement day itself, the day after, both kinds of due day, short months', () {
    const next = StatementDates(day: 20, due: 8, from: '2026-12');
    expect(next.closeMonthOf('2027-01-20'), '2027-01');
    expect(next.closeMonthOf('2027-01-21'), '2027-02');
    expect(next.closeMonthOf('2026-12-21'), '2027-01');
    expect(next.opens('2027-01'), '2026-12-21');
    expect(next.dueDate('2026-12'), '2027-01-08');
    const same = StatementDates(day: 1, due: 20, from: '2026-12');
    expect(same.dueDate('2027-01'), '2027-01-20');
    const end = StatementDates(day: 31, due: 15, from: '2026-12');
    expect(end.closes('2027-02'), '2027-02-28');
    expect(end.opens('2027-03'), '2027-03-01');
    expect(end.closeMonthOf('2027-02-28'), '2027-02');
    for (final d in [next, same, end]) {
      for (final m in ['2026-12', '2027-01', '2027-02', '2027-11']) {
        expect(d.closeMonthOfDue(d.dueDate(m)), m);
      }
    }
    expect(StatementDates.decode(next.encode())!.encode(), next.encode());
    expect([StatementDates.decode('{"x":1}'), StatementDates.decode('no'), StatementDates.decode('{"s":0,"d":5,"f":"2026-12"}')], everyElement(isNull));
  });

  test('instalments add up to the sen, one per statement', () {
    const d = StatementDates(day: 20, due: 8, from: '2026-12');
    final rows = planRows(plan: 'p', name: 'Headphones', account: visa, dates: d, totalCents: 10000, count: 3, firstMonth: '2026-12');
    expect(rows.map((r) => r.amountCents), [3334, 3333, 3333]);
    expect(rows.map((r) => r.dueDate), ['2027-01-08', '2027-02-08', '2027-03-08']);
    expect(rows.map((r) => r.name).last, 'Headphones 3/3');
    expect(planOf(rows.last.id), 'p');
  });

  group('a statement', () {
    final kv = {'stmt.6': const StatementDates(day: 20, due: 8, from: '2026-12').encode(), 'plan.buy': '{"a":6}'};
    const row = Bill(id: 'inst-buy-1', name: 'Headphones 1/2', kind: 'credit_card', dueDate: '2027-01-08', amountCents: 10000);
    final txns = [
      txn('a', '2026-12-20', 30000),
      txn('b', '2026-12-01', 2500, total: 10000), // split with friends: the card paid all of it
      txn('c', '2026-12-21', 700),
      txn('buy', '2026-12-05', 20000),
      txn('old', '2026-11-20', 9900), // before the first statement
      txn('other', '2026-12-05', 1234, on: bank),
    ];

    test('holds the purchases of its cycle and the instalment, and only what is new counts when it is paid', () {
      final b = book('2026-12-30', txns: txns, bills: [row, row.copyWith(id: 'inst-buy-2', dueDate: '2027-02-08')], kv: kv);
      final [closed, open] = b.accounts.single.statements;
      expect(closed.purchases.map((t) => t.id), ['a', 'b']);
      expect(closed.totalCents, 50000);
      expect(closed.open, isFalse);
      expect(closed.newSpending(50000), 10000);
      expect(closed.newSpending(50700), 10700, reason: 'a fee is new spending');
      expect(closed.newSpending(35000), 0, reason: 'never below zero');
      expect(open.totalCents, 10700);
      expect(open.open, isTrue);
      expect(b.toPayCents, 50000);
      expect(b.unpaid, isEmpty);
      expect(b.due.map((d) => (d.dueDate, d.cents)), [('2027-01-08', 50000), ('2027-02-08', null)]);
    });

    test('a changed total stays; once paid, it and its instalments are done', () {
      const stored = Bill(id: 'st-6-2026-12', name: 'Sample Visa statement', kind: 'credit_card', dueDate: '2027-01-08', amountCents: 51000);
      expect(book('2026-12-30', txns: txns, bills: [row, stored], kv: kv).accounts.single.statements.first.totalCents, 51000);
      final paid = book('2026-12-30', txns: txns, bills: [row, stored.copyWith(paidAt: const Value('2026-12-29'))], kv: kv);
      expect(paid.accounts.single.statements.single.open, isTrue);
      expect(paid.paid.map((x) => x.id), ['st-6-2026-12']);
      expect(paid.unpaid, isEmpty);
      expect(paid.paidOn(row), '2026-12-29');
      expect(paid.toPayCents, 0);
    });
  });

  test('a SPayLater bill from before joins the statement due that month, once, and an earlier one stands alone', () {
    const jan = Bill(id: 'spl-2027-01', name: 'SPayLater Dec bill', kind: 'spaylater', dueDate: '2027-01-01', amountCents: 21000);
    const feb = Bill(id: 'spl-2027-02', name: 'SPayLater Jan bill', kind: 'spaylater', dueDate: '2027-02-01', amountCents: 9000);
    final none = book('2026-12-30', bills: [jan, feb]);
    expect(none.unpaid.map((b) => b.id), ['spl-2027-01', 'spl-2027-02'], reason: 'nothing changes until the dates are set');
    final b = book('2026-12-30', bills: [jan, feb], kv: {'stmt.5': const StatementDates(day: 15, due: 1, from: '2027-01').encode()}, on: [atome, ...accounts]);
    expect(b.unpaid.map((x) => x.id), ['spl-2027-01']);
    expect(b.accounts.single.account.name, 'SPayLater', reason: 'not Atome, although it comes first');
    expect(b.accounts.single.statements.single.instalments.single.id, 'spl-2027-02');
  });

  test('your own bills: nothing until the amount is in, back to nothing on the 10th, and the due day is remembered', () {
    final kv = {'billtype.r': const BillType('r', 'Rent').encode(), 'billtype.gone': deletedBillValue};
    const dec = Bill(id: 'bt-r-2026-12', name: 'Rent', kind: 'other', dueDate: '2027-01-01', amountCents: 80000);
    final before = book('2027-01-09', bills: [dec], kv: kv);
    expect(before.types.single.name, 'Rent');
    expect(before.thisRound(before.types.single)?.amountCents, 80000);
    final after = book('2027-01-10', bills: [dec], kv: kv);
    expect(after.thisRound(after.types.single), isNull);
    expect(after.unpaid.single.id, dec.id, reason: 'still owed');
    expect(after.usualDue(after.types.single), '2027-02-01');
    expect(book('2027-03-10', bills: [dec], kv: kv).usualDue(after.types.single), '2027-04-01', reason: 'also after skipped rounds');
    expect(book('2027-01-10', kv: kv).usualDue(after.types.single), '2027-02-09');
  });

  test('a pay-later page goes to the account it names', () {
    const all = [atome, later, bank];
    expect(accountForHint(all, 'ShopeePay Later 3x')?.name, 'SPayLater');
    expect(accountForHint(all, 'Pay later with Atome')?.name, 'Atome');
    expect(isSynced('stmt.5') && isSynced('plan.x') && isSynced('billtype.x'), isTrue);
  });

  group('stored', () {
    late AppDatabase db;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.replaceCategories([
        CategoriesCompanion.insert(id: const Value(1), name: 'Shopping', kind: 'spend'),
        CategoriesCompanion.insert(id: const Value(4), name: 'Bills', kind: 'spend', capDefault: const Value(false)),
      ]);
      await db.replacePaymentMethods([for (final a in accounts) a.toCompanion(false)]);
    });
    tearDown(() => db.close());

    final today = todayKL();
    Future<int> overall() async {
      final planned = plannedIds(await db.getBills());
      return reviewMonth([for (final t in await db.allTxns()) if (!planned.contains(t.id)) t], today.substring(0, 7), capCents: 25000, today: today).spentCents;
    }

    Future<int> week() => db.weekSpentFor(mondayOf(today));

    test('paying a bill adds it to the month and the wallet, never the week; undo, pay again and delete stay in step', () async {
      final bill = Bill(id: 'bt-r-${roundOf(today)}', name: 'Rent', kind: 'other', dueDate: today, amountCents: 80000);
      expect(await payBill(db, bill, date: today, from: bank), isTrue);
      expect((await overall(), await week()), (80000, 0));
      expect(accountTotals(await db.allTxns(), accounts, month: true, today: today).firstWhere((t) => t.account == bank).cents, 80000);
      final entry = (await db.getTxn(billEntryId(bill.id)))!;
      expect((entry.categoryId, entry.countsTowardCap), (4, false));

      final paid = (await db.getBill(bill.id))!;
      await payBill(db, paid.copyWith(amountCents: 81000), date: today, from: bank);
      expect(await overall(), 81000);
      expect((await db.allTxns()).length, 1);

      await unpayBill(db, (await db.getBill(bill.id))!);
      expect((await overall(), (await db.getBill(bill.id))!.paidAt), (0, null));
      await payBill(db, bill, date: today, from: bank);
      expect(await overall(), 80000);

      await db.softDelete(billEntryId(bill.id));
      expect((await db.getBill(bill.id))!.paidAt, isNull, reason: 'deleted from Activity');
      await db.restore(billEntryId(bill.id));
      expect((await db.getBill(bill.id))!.paidAt, today);
    });

    test('nothing is written when there are no categories yet', () async {
      await db.replaceCategories([]);
      expect(await payBill(db, Bill(id: 'bill-one', name: 'Rent', kind: 'other', dueDate: today, amountCents: 100), date: today, from: bank), isFalse);
      expect(await db.getBills(), isEmpty);
    });

    test('a purchase on instalments stops counting, its statement counts it, and removing the plan brings it back', () async {
      final buy = txn('7b0c1f7e-1111-4222-8333-444455556666', today, 30000);
      await db.saveTxn(buy.toCompanion(false), const []);
      await db.saveTxn(txn('lunch', today, 2000).toCompanion(false), const []);
      expect((await overall(), await week()), (32000, 32000));

      final dates = await saveStatementDates(db, visa.id, day: parseYmd(today).day, due: 5);
      await savePlan(db, purchase: buy, name: 'Phone', account: visa, dates: dates, totalCents: 31000, count: 2, firstMonth: dates.from);
      expect((await overall(), await week()), (2000, 2000));

      final s = (await loadBillBook(db)).accounts.single.statements.single;
      expect(s.totalCents, 17500);
      await payBill(db, s.row(s.totalCents), date: today, from: bank, countCents: s.newSpending(s.totalCents));
      expect((await overall(), await week()), (17500, 2000));

      await deletePlan(db, buy.id);
      expect((await db.getBills()).map((b) => b.id), containsAll(['inst-${buy.id}-1', s.id]));
      expect((await db.getBills()).length, 2, reason: 'only the payment still to come is removed');
      expect(await overall(), 17500, reason: 'part of it was paid, so it does not count itself again');

      await unpayBill(db, (await db.getBill(s.id))!);
      await deletePlan(db, buy.id);
      expect((await overall(), await week()), (32000, 32000));
    });

    test('instalments that were running already: the latest payment is recorded, earlier ones are not', () async {
      final dates = await saveStatementDates(db, later.id, day: 15, due: 1);
      final plan = await savePlan(db, name: 'Phone', account: later, dates: dates, totalCents: 60000, count: 6, firstMonth: dates.from, paid: 2, latest: (date: today, from: bank));
      final rows = await db.getBills();
      expect(rows.map((b) => b.name), ['Phone 2/6', 'Phone 3/6', 'Phone 4/6', 'Phone 5/6', 'Phone 6/6']);
      expect((await overall(), await week()), (10000, 0));
      var b = await loadBillBook(db);
      expect(b.paid.single.id, 'inst-$plan-2');
      expect(b.accounts.single.statements.single.instalments.single.name, 'Phone 3/6');
      expect((b.accounts.single.later.length, b.toPayCents), (3, 0));

      await unpayBill(db, b.paid.single);
      b = await loadBillBook(db);
      expect(await overall(), 0);
      expect(b.unpaid.single.name, 'Phone 2/6');
      await deletePlan(db, plan);
      expect(await db.getBills(), isEmpty);
    });

    test('new dates move the instalments; removing the dates keeps paid ones paid', () async {
      final dates = await saveStatementDates(db, later.id, day: 15, due: 1);
      await savePlan(db, name: 'Shoes', account: later, dates: dates, totalCents: 9000, count: 3, firstMonth: dates.from);
      final moved = await saveStatementDates(db, later.id, day: 15, due: 25);
      expect(moved.from, dates.from);
      final due = [for (final b in await db.getBills()) b.dueDate]..sort();
      expect(due, [for (var i = 0; i < 3; i++) moved.dueDate(rec.shiftMonth(dates.from, i))]);

      final s = (await loadBillBook(db)).accounts.single.statements.single;
      await payBill(db, s.row(3000), date: today, from: bank, countCents: 3000);
      await clearStatementDates(db, later.id);
      final b = await loadBillBook(db);
      expect(b.accounts, isEmpty);
      expect((b.unpaid.length, b.paid.length), (2, 2));
      expect(b.toPayCents, 6000);
    });

    test('a wallet reporting the same payment is recognised by the full amount', () async {
      final bill = Bill(id: 'st-6-2026-12', name: 'Sample Visa statement', kind: 'credit_card', dueDate: today, amountCents: 50000);
      await payBill(db, bill, date: today, from: bank, countCents: 10000);
      expect(findSameNow(await db.allTxns(), cents: 50000, at: DateTime.now(), date: today, detected: true)?.id, 'bill-st-6-2026-12');
    });

    test('every id fits what the server takes', () {
      final ok = RegExp(r'^[A-Za-z0-9_-]{6,64}$');
      const uuid = '7b0c1f7e-1111-4222-8333-444455556666';
      for (final id in ['bt-$uuid-2026-12', 'inst-$uuid-60', 'inst-rec-$uuid-2026-12-60', 'st-123-2026-12', uuid, 'spl-2027-01']) {
        expect(billEntryId(id), matches(ok));
      }
    });
  });

  testWidgets('add a bill, enter its amount and pay it; plan instalments and see them on the statement', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.replaceCategories([CategoriesCompanion.insert(id: const Value(4), name: 'Bills', kind: 'spend', capDefault: const Value(false))]);
      await db.replacePaymentMethods([for (final a in accounts) a.toCompanion(false)]);
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await settle();
    }

    Future<void> type(String label, String text) => tester.enterText(find.widgetWithText(TextField, label), text);

    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), syncProvider.overrideWith(_FakeSync.new), detectedProvider.overrideWith(_NoDetected.new)],
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: BillsPage())),
    ));
    await settle();

    await tap('Add');
    await tap('Bill');
    await type('Name', 'Unifi');
    await tap('Save bill');
    expect(find.text('No amount yet'), findsOneWidget);
    expect(find.text('RM 0.00'), findsOneWidget);
    await tap('Enter amount');
    await type('Amount this time (optional)', '129');
    await tap('Save changes');
    expect(find.text('RM 129.00 to pay'), findsOneWidget);
    final now = nowIso();
    await tester.runAsync(() => db.saveTxn(txn('det-1', todayKL(), 12900, on: bank).copyWith(createdAt: now, updatedAt: now).toCompanion(false), const []));
    await tap('Mark paid');
    expect(find.text('Paid from'), findsOneWidget);
    await tap('Mark paid');
    expect(find.text('Is this the same payment?'), findsOneWidget, reason: 'the bank app reported it already');
    await tap('Same payment');
    expect(find.text('Nothing to pay right now'), findsOneWidget);
    final entry = (await tester.runAsync(db.allTxns))!.singleWhere((t) => t.deletedAt == null);
    expect((entry.merchant, entry.amountCents, entry.countsTowardCap, entry.paymentMethod), ('Unifi', 12900, false, 'Maybank'));

    await tap('Add');
    await tap('Instalment');
    await type('What you bought', 'Headphones');
    await tap('SPayLater');
    await type('Total to repay', '300');
    await type('Payments in all', '3');
    await tap('Save instalments');
    expect(find.text('Enter the statement day and due day, from 1 to 31.'), findsOneWidget);
    await type('Statement day', '15');
    await type('Due day', '1');
    await settle();
    expect(find.text('3 payments of RM 100.00'), findsOneWidget);
    await tap('Save instalments');
    expect(find.text('RM 100.00'), findsOneWidget);
    expect(find.text('2 payments after that, RM 200.00'), findsOneWidget);
    expect(find.textContaining('Building up, closes 15'), findsOneWidget);
    await tap('RM 100.00');
    expect(find.text('Headphones 1/3'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });

  testWidgets('a closed statement is paid: the month gets only what is new, the week nothing', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final today = todayKL();
    final dates = StatementDates(day: parseYmd(addDays(today, -1)).day, due: parseYmd(addDays(today, 8)).day);
    final from = rec.shiftMonth(dates.closeMonthOf(today), -1);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final shots = Platform.environment['CUKUP_SHOTS'];
    await tester.runAsync(() async {
      Future<ByteData> bytes(String path) => File(path).readAsBytes().then((b) => ByteData.view(b.buffer));
      final jakarta = FontLoader('PlusJakartaSans');
      for (final f in ['400Regular', '600SemiBold', '800ExtraBold']) {
        jakarta.addFont(bytes('assets/fonts/PlusJakartaSans_$f.ttf'));
      }
      await jakarta.load();
      if (shots != null) await (FontLoader('MaterialIcons')..addFont(bytes('C:/src/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'))).load();
      await db.replaceCategories([CategoriesCompanion.insert(id: const Value(4), name: 'Bills', kind: 'spend', capDefault: const Value(false))]);
      await db.replacePaymentMethods([for (final a in accounts) a.toCompanion(false)]);
      await db.setKv('stmt.6', StatementDates(day: dates.day, due: dates.due, from: from).encode());
      await db.setKv('billtype.r', const BillType('r', 'Rent').encode());
      await db.setKv('billtype.u', const BillType('u', 'Unifi').encode());
      final kept = StatementDates.decode(await db.getKv('stmt.6'))!;
      await db.saveTxn(txn('shop', addDays(today, -3), 40000).toCompanion(false), const []);
      await savePlan(db, name: 'Headphones', account: visa, dates: kept, totalCents: 30000, count: 3, firstMonth: from);
      await db.saveBill(Bill(id: 'bt-r-${roundOf(today)}', name: 'Rent', kind: 'other', dueDate: addDays(today, 2), amountCents: 80000).toCompanion(false));
      await db.saveBill(Bill(id: 'spl-old', name: 'SPayLater Nov bill', kind: 'spaylater', dueDate: addDays(today, -4), amountCents: 4210).toCompanion(false));
    });
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> shot(String name) async {
      if (shots == null) return;
      await tester.runAsync(() async {
        final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot'))).toImage(pixelRatio: 2);
        await File('$shots/$name.png').writeAsBytes((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(RepaintBoundary(
      key: const Key('shot'),
      child: ProviderScope(
        overrides: [dbProvider.overrideWithValue(db), syncProvider.overrideWith(_FakeSync.new), detectedProvider.overrideWith(_NoDetected.new)],
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const Scaffold(body: BillsPage())),
      ),
    ));
    await settle();
    await shot('bills');
    expect(find.text('RM 1,342.10 to pay'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(Card), matching: find.text('Mark paid')));
    await settle();
    expect(find.textContaining('Paying adds RM 100.00'), findsOneWidget);
    await shot('pay');
    await tester.tap(find.text('Mark paid').last);
    await settle();
    final entry = (await tester.runAsync(() => db.getTxn('bill-st-6-$from')))!;
    expect((entry.amountCents, entry.receiptTotalCents, entry.countsTowardCap), (10000, 50000, false));
    expect(find.text('RM 842.10 to pay'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await settle();
    await tester.tap(find.text('Instalment'));
    await settle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'SPayLater'));
    await settle();
    await tester.enterText(find.widgetWithText(TextField, 'What you bought'), 'Phone');
    await tester.enterText(find.widgetWithText(TextField, 'Statement day'), '15');
    await tester.enterText(find.widgetWithText(TextField, 'Due day'), '1');
    await tester.enterText(find.widgetWithText(TextField, 'Total to repay'), '600');
    await tester.enterText(find.widgetWithText(TextField, 'Payments in all'), '6');
    await tester.enterText(find.widgetWithText(TextField, 'Already paid'), '2');
    await settle();
    expect(find.text('4 payments left of RM 100.00. The next one is 3/6.'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await settle();
    await shot('plan');
    await tester.ensureVisible(find.text('Save instalments'));
    await tester.tap(find.text('Save instalments'));
    await settle();
    if (find.text('Save anyway').evaluate().isNotEmpty || find.text('Different, save both').evaluate().isNotEmpty) fail('nothing like it was logged');
    final latest = (await tester.runAsync(db.allTxns))!.singleWhere((t) => t.merchant == 'Phone 2/6');
    expect((latest.amountCents, latest.countsTowardCap, latest.paymentMethod, latest.spentAt), (10000, false, 'Maybank', today));
    expect(find.text('3 payments after that, RM 300.00'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
