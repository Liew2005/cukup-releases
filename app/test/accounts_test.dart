import 'dart:io';
import 'dart:ui' as ui;

import 'package:cukup/core/accounts.dart';
import 'package:cukup/core/bills.dart' show StatementDates;
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/core/time.dart';
import 'package:cukup/data/api.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/core/ledger.dart';
import 'package:cukup/data/updater.dart';
import 'package:cukup/features/account_card.dart';
import 'package:cukup/features/account_edit_page.dart';
import 'package:cukup/features/accounts_page.dart';
import 'package:cukup/features/home_page.dart';
import 'package:cukup/features/quick_page.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const rhb = 'Sample Fuel Visa Credit Card \u2022\u20224242';

Txn t(String id, int cents, {String pay = 'credit_card', String? method, String day = '2026-12-10', String direction = 'spend', int? total}) => Txn(
      id: id, spentAt: day, merchant: id, amountCents: cents, receiptTotalCents: total, taxCents: 0, direction: direction, categoryId: 1, paymentType: pay, paymentMethod: method,
      countsTowardCap: true, source: 'quick', createdAt: '${day}T00:00:00.000Z', updatedAt: '${day}T00:00:00.000Z');

const cash = PayMethod(id: 4, name: 'Cash', type: 'cash', sortOrder: 1);
const visa = PayMethod(id: 6, name: rhb, type: 'credit_card', sortOrder: 2, last4: '4242', walletName: rhb);
const tng = PayMethod(id: 1, name: 'TNG', type: 'ewallet', sortOrder: 3);

/// The server's side of accounts, in memory.
class Server extends ApiClient {
  Server(this.rows) : super(AuthStore(), onUnauthorized: () {});
  List<PayMethod> rows;
  final calls = <Map<String, dynamic>>[];
  static Map<String, dynamic> _json(PayMethod p) => {'id': p.id, 'name': p.name, 'type': p.type, 'sort_order': p.sortOrder, 'bank': p.bank, 'last4': p.last4, 'color': p.color, 'wallet_name': p.walletName};
  static PayMethod _row(Map<String, dynamic> m) => PayMethod(id: m['id'] as int, name: m['name'] as String, type: m['type'] as String, sortOrder: m['sort_order'] as int, bank: m['bank'] as String?, last4: m['last4'] as String?, color: m['color'] as String?, walletName: m['wallet_name'] as String?);
  @override
  Future<List<dynamic>> paymentMethods() async => [for (final p in rows) _json(p)]..sort((a, b) => (a['sort_order'] as int).compareTo(b['sort_order'] as int));
  @override
  Future<void> addPaymentMethod(Map<String, dynamic> body) async {
    calls.add({'add': body});
    rows = [...rows, _row({'id': 50 + rows.length, 'sort_order': 50 + rows.length, 'bank': null, 'last4': null, 'color': null, 'wallet_name': null, ...body})];
  }

  @override
  Future<String?> putPaymentMethod(int id, Map<String, dynamic> body) async {
    calls.add({'put': id, ...body});
    final old = rows.firstWhere((p) => p.id == id);
    rows = [for (final p in rows) p.id == id ? _row({..._json(p), ...body}) : p];
    return body['name'] != null && body['name'] != old.name ? '2026-12-23T10:00:00.000Z' : null;
  }

  @override
  Future<void> deletePaymentMethod(int id) async => rows = [for (final p in rows) if (p.id != id) p];
}

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

class _FakeLedger extends LedgerController {
  @override
  Ledger build() => Ledger();
}

class _NoInbox extends DetectedController {
  @override
  List<Detected> build() => const [];
  @override
  Future<bool> reload({bool sync = true}) async => false;
}

TxnsCompanion row(String id, int cents, String pay, String? method, {String? day, String merchant = 'Kopitiam'}) => TxnsCompanion.insert(
    id: id, spentAt: day ?? todayKL(), merchant: merchant, amountCents: cents, categoryId: 1, paymentType: pay, paymentMethod: Value(method), createdAt: '2026-12-01T00:00:00.000Z', updatedAt: '2026-12-01T00:00:00.000Z');

void main() {
  group('totals', () {
    final all = [
      t('petrol', 6000, method: rhb),
      t('lunch', 1500, pay: 'ewallet', method: 'tng'), // names match whatever their case
      t('old cash', 700, pay: 'cash'), // from before entries had a name
      t('split dinner', 3000, pay: 'cash', method: 'Cash', total: 9000),
      t('gone', 2000, method: 'Maybank Visa'),
      t('november', 5000, method: rhb, day: '2026-11-30'),
      t('salary', 300000, pay: 'debit', direction: 'income'),
    ];

    test('every spending entry is on exactly one card, so the cards add up', () {
      for (final (month, want) in [(true, 13200), (false, 18200)]) {
        final r = accountTotals(all, const [cash, visa, tng], month: month, today: '2026-12-23');
        expect(r.first.sumCents, want);
        expect(r.fold<int>(0, (a, x) => a + x.cents), want);
      }
    });

    test('each account has its own, a split counts your share, and deleted accounts share one card', () {
      final r = accountTotals(all, const [cash, visa, tng], month: true, today: '2026-12-23');
      expect([for (final x in r) x.cents], [3700, 6000, 1500, 2000]);
      expect(r.last.account, isNull);
      expect(r[1].shareText(true), '45% of this month');
    });

    test('no deleted card while nothing was deleted, and it does not come and go with the period', () {
      expect(accountTotals([all.first], const [visa], month: true, today: '2026-12-23').length, 1);
      final r = accountTotals([t('gone', 2000, method: 'Maybank Visa', day: '2026-10-01')], const [visa], month: true, today: '2026-12-23');
      expect(r.length, 2);
      expect(r.last.shareText(true), 'Nothing this month');
    });
  });

  test('a card shows its digits once', () {
    expect(shownName(rhb, '4242'), 'Sample Fuel Visa Credit Card');
    expect(shownName('Shell card', '4242'), 'Shell card');
    expect(shownName('4242', '4242'), '4242');
    expect(shownName('AmBank (joint) 5151', '5151'), 'AmBank (joint)');
  });

  test('a Google Wallet card finds its account by wallet name, by name, or by its digits', () {
    const renamed = PayMethod(id: 6, name: 'Shell card', type: 'credit_card', sortOrder: 2, last4: '4242', walletName: rhb);
    const byHand = PayMethod(id: 8, name: 'My RHB', type: 'credit_card', sortOrder: 4, last4: '4242');
    const twin = PayMethod(id: 9, name: 'Other bank', type: 'debit', sortOrder: 5, last4: '4242');
    expect(accountOfCard(const [cash, renamed], rhb.toUpperCase())?.id, 6);
    expect(accountOfCard(const [cash, visa], rhb)?.id, 6);
    expect(accountOfCard(const [cash, byHand], rhb)?.id, 8);
    expect(accountOfCard(const [byHand, twin], rhb), isNull, reason: 'two cards with the same digits: do not guess');
    expect(accountOfCard(const [cash], rhb), isNull);
  });

  test('without a pick, a payment starts on your account of that kind', () {
    expect(accountNameFor(const [cash, tng], 'ewallet'), 'TNG'); // E-wallet was renamed
    expect(accountNameFor(const [cash], 'ewallet'), 'E-wallet');
  });

  test('a whole card number that is pasted is cut to its last 4', () {
    TextEditingValue v(String s) => TextEditingValue(text: s);
    final f = Last4Formatter();
    expect(f.formatEditUpdate(v(''), v('4111 1111 1111 4242')).text, '4242');
    expect(f.formatEditUpdate(v('4242'), v('42429')).text, '4242');
    expect(f.formatEditUpdate(v('23'), v('23a')).text, '23');
  });

  group('rename', () {
    test('everything paid with it follows, and an edit still waiting stays newer than the server copy', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.replacePaymentMethods([cash.toCompanion(false), tng.toCompanion(false)]);
      await db.saveTxnFromServer(row('synced', 100, 'cash', 'CASH'), const []);
      await db.saveTxnFromServer(row('unnamed', 200, 'cash', null), const []);
      await db.saveTxn(row('waiting', 300, 'cash', 'Cash'), const []);
      await db.saveTxnFromServer(row('other', 400, 'debit', null), const []);
      await db.setKv('paymethod.kopitiam', 'Cash');
      final api = Server(const [cash, tng]);
      await changeAccount(api, db, cash, {'name': 'Wallet cash'});
      await refreshPaymentMethods(api, db);

      expect([for (final id in ['synced', 'unnamed', 'waiting', 'other']) (await db.getTxn(id))!.paymentMethod], ['Wallet cash', 'Wallet cash', 'Wallet cash', null]);
      expect((await db.getTxn('waiting'))!.updatedAt, '2026-12-23T10:00:00.001Z');
      expect((await db.getTxn('synced'))!.updatedAt, '2026-12-01T00:00:00.000Z', reason: 'the next sync brings the server copy');
      expect(await db.getKv('paymethod.kopitiam'), 'Wallet cash');
      final r = accountTotals(await db.watchTxns().first, await db.getPaymentMethods(), month: false, today: todayKL());
      expect(r.first.cents, 600);
    });

    test('changing only the colour touches no entry', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.saveTxnFromServer(row('a', 100, 'cash', null), const []);
      await changeAccount(Server(const [cash]), db, cash, {'color': 'blue', 'name': 'Cash'});
      expect((await db.getTxn('a'))!.paymentMethod, isNull);
    });
  });

  test('a payment from a renamed card lands on its account and adds no second one', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    const renamed = PayMethod(id: 6, name: 'Shell card', type: 'credit_card', sortOrder: 2, last4: '4242', walletName: rhb);
    final api = Server(const [cash, renamed]);
    final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db), apiProvider.overrideWithValue(api), syncProvider.overrideWith(_FakeSync.new), detectedProvider.overrideWith(_NoInbox.new)]);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Other', kind: 'spend')]);
    await refreshPaymentMethods(api, db);
    Detected pay(String id, String card) => Detected(id: id, at: DateTime.utc(2026, 12, 23, 4).millisecondsSinceEpoch, app: 'Google Wallet', kind: 'card', title: 'Shell', text: '', cents: 6000, shop: 'Shell Kajang', card: card);
    final ctl = c.read(detectedProvider.notifier);
    expect(await ctl.save(pay('n1', rhb), const ConfirmChoice(paymentType: 'credit_card')), isTrue);
    expect((await db.getTxn('det-n1'))!.paymentMethod, 'Shell card');
    expect(api.calls, isEmpty);

    // a card never seen before still becomes an account, with its digits
    expect(await ctl.save(pay('n2', 'AmBank Visa \u2022\u20225151'), const ConfirmChoice(paymentType: 'credit_card')), isTrue);
    expect(api.calls.single['add'], {'name': 'AmBank Visa \u2022\u20225151', 'type': 'credit_card', 'wallet_name': 'AmBank Visa \u2022\u20225151', 'last4': '5151'});
    expect((await db.getPaymentMethods()).last.last4, '5151');
  });

  test('a phone on version 7 (2.3.0) upgrades with its entries and accounts', () async {
    final dir = await Directory.systemTemp.createTemp('cukup-mig8');
    final file = File('${dir.path}/old.sqlite');
    try {
      var db = AppDatabase.forTesting(NativeDatabase(file));
      await db.replacePaymentMethods([cash.toCompanion(false), const PayMethod(id: 6, name: rhb, type: 'credit_card', sortOrder: 2).toCompanion(false)]);
      await db.saveTxn(row('wait-1', 980, 'credit_card', rhb), const []);
      for (final c in ['bank', 'last4', 'color', 'wallet_name']) {
        await db.customStatement('ALTER TABLE payment_methods DROP COLUMN $c');
      }
      await db.customStatement('PRAGMA user_version = 7');
      await db.close();

      db = AppDatabase.forTesting(NativeDatabase(file));
      final accounts = await db.getPaymentMethods();
      expect([for (final a in accounts) a.name], ['Cash', rhb]);
      expect(accounts.last.last4, isNull); // arrives with the next sync
      expect((await db.opsToSend()).single.entityId, 'wait-1');
      expect(accountTotals(await db.watchTxns().first, accounts, month: false, today: todayKL()).last.cents, 980);
      await db.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  group('screens', () {
    late AppDatabase db;
    late Server api;

    /// With CUKUP_SHOTS set to a folder, screens are also drawn there with the real fonts.
    final shots = Platform.environment['CUKUP_SHOTS'];
    Future<void> shot(WidgetTester tester, String name) async {
      if (shots == null) return;
      await tester.runAsync(() async {
        final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot'))).toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
      });
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> open(WidgetTester tester, String at, {List<PayMethod>? accounts, double text = 1, Size size = const Size(390, 844), bool entries = true}) async {
      // The app's own font: the test font is far wider, which would say nothing about what fits.
      await tester.runAsync(() async {
        final jakarta = FontLoader('PlusJakartaSans');
        for (final f in ['400Regular', '600SemiBold', '800ExtraBold']) {
          jakarta.addFont(File('assets/fonts/PlusJakartaSans_$f.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
        }
        await jakarta.load();
      });
      if (shots != null) {
        await tester.runAsync(() async {
          final icons = FontLoader('MaterialIcons')..addFont(File('C:/src/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytes().then((b) => ByteData.view(b.buffer)));
          await icons.load();
        });
      }
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      db = AppDatabase.forTesting(NativeDatabase.memory());
      api = Server(accounts ??
          const [
            PayMethod(id: 6, name: 'Sample Fuel Visa Credit Card \u2022\u20221234', type: 'credit_card', sortOrder: 1, last4: '1234', color: 'red', walletName: 'x'),
            PayMethod(id: 7, name: 'Sample Points Visa Signature \u2022\u20225678', type: 'credit_card', sortOrder: 2, last4: '5678', color: 'blue'),
            PayMethod(id: 1, name: 'TNG', type: 'ewallet', sortOrder: 3),
            PayMethod(id: 4, name: 'Cash', type: 'cash', sortOrder: 4),
          ]);
      await tester.runAsync(() async {
        await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
        if (api.rows.isNotEmpty) await refreshPaymentMethods(api, db);
        if (entries) {
          await db.saveTxnFromServer(row('a', 6000, 'credit_card', api.rows.firstOrNull?.name, merchant: 'Shell Kajang'), const []);
          await db.saveTxnFromServer(row('b', 8430, 'credit_card', api.rows.firstOrNull?.name, merchant: 'Jaya Grocer'), const []);
          await db.saveTxnFromServer(row('c', 1340, 'ewallet', 'TNG', merchant: 'Tealive'), const []);
          await db.saveTxnFromServer(row('d', 9990, 'credit_card', 'Old Maybank', merchant: 'Uniqlo'), const []);
        }
      });
      final router = GoRouter(initialLocation: '/', routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
        GoRoute(path: '/accounts', builder: (_, _) => const AccountsPage()),
        GoRoute(path: '/accounts/:id', builder: (_, s) => AccountsPage(openId: s.pathParameters['id'])),
        GoRoute(path: '/quick', builder: (_, s) => QuickPage(accountId: int.tryParse(s.uri.queryParameters['account'] ?? ''))),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          apiProvider.overrideWithValue(api),
          syncProvider.overrideWith(_FakeSync.new),
          ledgerProvider.overrideWith(_FakeLedger.new),
          detectedProvider.overrideWith(_NoInbox.new),
          updateProvider.overrideWith((ref) async => null),
        ],
        child: RepaintBoundary(key: const Key('shot'), child: MaterialApp.router(debugShowCheckedModeBanner: false, theme: buildTheme(), routerConfig: router)),
      ));
      await settle(tester);
      if (at != '/') {
        router.push(at);
        await settle(tester);
      }
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
      await tester.runAsync(db.close);
    }

    testWidgets('Home has the row, and a card opens on itself', (tester) async {
      await open(tester, '/');
      expect(find.text('Accounts'), findsOneWidget);
      await shot(tester, 'home');
      await tester.tap(find.text('Sample Points Visa Signature'));
      await settle(tester);
      expect(find.text('Account 2 of 5'), findsOneWidget);
      await close(tester);
    });

    testWidgets('sliding changes the account and its entries; the last cards are Deleted accounts and Add', (tester) async {
      await open(tester, '/accounts');
      expect(find.text('RM 257.60'), findsOneWidget); // everything
      expect(find.text('RM 144.30'), findsOneWidget);
      expect(find.text('Jaya Grocer'), findsOneWidget);
      await shot(tester, 'accounts');
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 900);
      await settle(tester);
      expect(find.text('Account 2 of 5'), findsOneWidget);
      expect(find.text('Nothing paid with it this month.'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('Next account'));
        await settle(tester);
      }
      expect(find.text('Paid with deleted accounts'), findsOneWidget);
      expect(find.textContaining('Old Maybank'), findsOneWidget);
      expect(find.text('Edit account'), findsNothing);
      await shot(tester, 'deleted');
      await tester.tap(find.byTooltip('Next account'));
      await settle(tester);
      expect(find.text('New account'), findsOneWidget);
      await shot(tester, 'add');
      await tester.tap(find.text('Add an account'));
      await settle(tester);
      expect(find.byType(AccountEditPage), findsOneWidget);
      await close(tester);
    });

    testWidgets('editing: the card follows, the new name is saved and its entries come along', (tester) async {
      await open(tester, '/accounts');
      await tester.tap(find.text('Edit account'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Shell card');
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Bank (optional)'), 'RHB');
      await tester.pump();
      expect(tester.widget<AccountCard>(find.byType(AccountCard).last).name, 'Shell card');
      await shot(tester, 'edit');
      await tester.enterText(find.widgetWithText(TextField, 'Last 4 digits'), '12');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.textContaining('all 4 digits'), findsOneWidget);
      expect(api.calls, isEmpty);
      await tester.enterText(find.widgetWithText(TextField, 'Last 4 digits'), '1234');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(api.calls.single, {'put': 6, 'name': 'Shell card', 'type': 'credit_card', 'color': 'red', 'bank': 'RHB', 'last4': '1234'});
      expect(find.byType(AccountEditPage), findsNothing);
      expect(find.text('Paid with Shell card'), findsOneWidget);
      expect(find.text('RM 144.30'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a statement day and due day are kept with the account, both or neither', (tester) async {
      await open(tester, '/accounts/6');
      await tester.tap(find.text('Edit account'));
      await settle(tester);
      Future<void> save() async {
        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await settle(tester);
      }

      await tester.enterText(find.widgetWithText(TextField, 'Statement day'), '20');
      await save();
      expect(find.text('Enter both days, from 1 to 31.'), findsOneWidget);
      expect(api.calls, isEmpty);
      await tester.enterText(find.widgetWithText(TextField, 'Due day'), '8');
      await save();
      final kept = StatementDates.decode(await tester.runAsync<String?>(() => db.getKv('stmt.6')))!;
      expect((kept.day, kept.due, kept.from), (20, 8, kept.closeMonthOf(todayKL())));
      await close(tester);
    });

    testWidgets('holding a card moves it', (tester) async {
      await open(tester, '/accounts');
      await tester.longPress(find.text('Sample Fuel Visa Credit Card'));
      await settle(tester);
      expect(find.text('Move left'), findsNothing); // it is the first
      await tester.tap(find.text('Move right'));
      await settle(tester);
      expect([for (final a in await tester.runAsync(db.getPaymentMethods) ?? const <PayMethod>[]) a.id], [7, 6, 1, 4]);
      expect(find.text('Account 2 of 5'), findsOneWidget);
      await close(tester);
    });

    testWidgets('Add spending opens Quick add with the account picked', (tester) async {
      await open(tester, '/accounts/1');
      await tester.tap(find.text('Add spending'));
      await settle(tester);
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'TNG')).selected, isTrue);
      await close(tester);
    });

    testWidgets('before the first sync the built-in accounts show, and editing explains why it waits', (tester) async {
      await open(tester, '/accounts', accounts: const [], entries: false);
      expect(find.text('RM 0.00'), findsWidgets);
      await tester.tap(find.text('Edit account'));
      await settle(tester);
      expect(find.textContaining('Connect once to sync'), findsOneWidget);
      await close(tester);
    });

    testWidgets('one account with a long name, a small phone and large text all fit', (tester) async {
      const long = PayMethod(id: 7, name: 'Maybank Islamic World Mastercard Ikhwan!', type: 'credit_card', sortOrder: 1, last4: '5678', bank: 'Maybank Islamic Berhad Malaysia');
      await open(tester, '/', accounts: const [long], text: 1.6, size: const Size(340, 700), entries: false);
      await shot(tester, 'home_large');
      await tester.ensureVisible(find.text('See all').first);
      await tester.tap(find.text('See all').first);
      await settle(tester);
      expect(find.text('Account 1 of 1'), findsOneWidget);
      await shot(tester, 'accounts_large');
      await tester.ensureVisible(find.text('Edit account'));
      await tester.tap(find.text('Edit account'));
      await settle(tester);
      await shot(tester, 'edit_large');
      expect(tester.takeException(), isNull); // no overflow
      await close(tester);
    });
  });
}
