import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/import_parser.dart';
import 'package:cukup/core/pay_hint.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/api.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/data/receipt_models.dart';
import 'package:cukup/data/scan_service.dart';
import 'package:cukup/features/reading_page.dart';
import 'package:cukup/features/review_page.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

// Made-up order pages, worded the way the shopping apps word theirs.
const _shopee = '''
Order Details
Kedai Contoh
Kabel USB-C 1m
x2 RM 25.90
Merchandise Subtotal RM51.80
Shipping Subtotal RM4.90
Shopee Voucher -RM5.00
Order Total RM51.70
Payment Method SPayLater
Order ID 2612243ABCDEFG
Order Time 24-12-2026 20:15
''';
const _taobao = '''
订单详情
示例小店
衬衫 ¥99.00
运费 ¥0.00
优惠 -¥13.00
实付款 ¥86.00
订单编号 4123456789012345678
支付方式 支付宝
2026-12-20 10:11:12
''';

const _accounts = [
  PayMethod(id: 1, name: 'TNG eWallet', type: 'ewallet', sortOrder: 1),
  PayMethod(id: 2, name: 'ShopeePay', type: 'ewallet', sortOrder: 2),
  PayMethod(id: 3, name: 'Sample Fuel Visa', type: 'credit_card', sortOrder: 3, last4: '1234'),
  PayMethod(id: 4, name: 'Sample Points Visa', type: 'credit_card', sortOrder: 4, last4: '5678'),
  PayMethod(id: 5, name: 'Sample Bank', type: 'debit', sortOrder: 5),
  PayMethod(id: 6, name: 'SPayLater', type: 'spaylater', sortOrder: 6),
];

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

class _FakeLedger extends LedgerController {
  @override
  Ledger build() => Ledger();
  @override
  Future<void> saveSplit(String txnId, Map<String, dynamic>? split, List<Debt> debts) async {}
}

class _NoInbox extends DetectedController {
  @override
  List<Detected> build() => const [];
}

/// Reads [text] the way it is read without internet.
class _Offline extends ScanService {
  _Offline(this.text) : super(ApiClient(AuthStore(), onUnauthorized: () {}));
  final String text;
  bool? asPayment;
  @override
  Future<ParsedReceipt> scan(String imagePath, {bool payment = false}) async {
    asPayment = payment;
    return ScanService.readScreenshot(text, today: '2026-12-24') ?? (throw ScanFailure('nothing'));
  }
}

void main() {
  test('a Shopee order: what was paid in the end, not the subtotal, shipping or voucher', () {
    final p = parseImport(_shopee, today: '2026-12-24')!;
    expect(p.amountCents, 5170);
    expect(p.payHint, 'SPayLater');
    expect(p.reference, '2612243ABCDEFG');
    expect(p.date, '2026-12-24');
    expect(p.payee, 'Shopee');
  });

  test('a total on the line under its label', () => expect(parseImport('Subtotal\nRM 60.00\nTotal Payment\nRM 45.90', today: '2026-12-24')!.amountCents, 4590));

  test('a Taobao order in yuan has no ringgit amount', () {
    final p = parseImport(_taobao, today: '2026-12-24')!;
    expect(p.amountCents, isNull);
    expect(p.foreignCents, 8600);
    expect(p.reference, '4123456789012345678');
    expect(ScanService.readScreenshot(_taobao, today: '2026-12-24')!.hints().first, 'The page says ¥86.00. Enter what you paid in RM.');
  });

  test('the server says the same things in its own words', () {
    final r = ParsedReceipt.fromServer({'merchant': 'Shopee: Kedai Contoh', 'items': <dynamic>[], 'total_cents': null, 'foreign_cents': 8600, 'currency': 'CNY', 'payment_hint': 'Alipay', 'reference': 'X1', 'confidence': 0.9});
    expect(r.payHint, 'Alipay');
    expect(r.hints().first, contains('¥86.00'));
    expect(ParsedReceipt.fromServer({'merchant': 'A', 'items': <dynamic>[], 'total_cents': 100}).payHint, isNull);
  });

  test('how it was paid finds the right account, and never guesses', () {
    String? find(String? hint) => accountForHint(_accounts, hint)?.name;
    expect(find('SPayLater'), 'SPayLater');
    expect(find('ShopeePay Later 3x instalment'), 'SPayLater');
    expect(find('ShopeePay Balance'), 'ShopeePay');
    expect(find("Touch 'n Go eWallet"), 'TNG eWallet');
    expect(find('Visa **** 5678'), 'Sample Points Visa');
    expect(find('Credit Card'), isNull, reason: 'two credit cards');
    expect(find('Online Banking (FPX)'), 'Sample Bank');
    expect(find('GrabPay'), isNull, reason: 'no such account');
    expect(find('Cash on Delivery'), isNull);
    expect(find(null), isNull);
  });

  group('from the screenshot to the entry', () {
    late AppDatabase db;
    late _Offline scan;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> open(WidgetTester tester, String text) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      db = AppDatabase.forTesting(NativeDatabase.memory());
      scan = _Offline(text);
      await tester.runAsync(() async {
        await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Shopping', kind: 'spend')]);
        await db.replacePaymentMethods([for (final a in _accounts) a.toCompanion(false)]);
      });
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Home'))), // nothing here has loaded the accounts, as after a cold start
        GoRoute(path: '/reading', builder: (_, s) => ReadingPage(path: s.extra as String)),
        GoRoute(path: '/add', builder: (_, _) => const Scaffold(body: Text('By hand'))),
        GoRoute(path: '/review', builder: (_, s) => ReviewPage(parsed: s.extra as ParsedReceipt?)),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          syncProvider.overrideWith(_FakeSync.new),
          ledgerProvider.overrideWith(_FakeLedger.new),
          detectedProvider.overrideWith(_NoInbox.new),
          scanServiceProvider.overrideWithValue(scan),
        ],
        child: MaterialApp.router(routerConfig: router, theme: buildTheme()),
      ));
      await settle(tester);
      router.push('/reading', extra: 'shot.png');
      await settle(tester);
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await settle(tester);
    }

    Future<List<Txn>> entries(WidgetTester tester) async => (await tester.runAsync(db.allTxns))!;

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
      await tester.runAsync(db.close);
    }

    testWidgets('SPayLater is filled in from the page and stays out of the cap', (tester) async {
      await open(tester, _shopee);
      expect(scan.asPayment, isTrue);
      expect(find.byType(ReviewPage), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('Read from the screenshot'), 300, scrollable: find.byType(Scrollable).first);
      await tap(tester, find.text('Save RM 51.70'));
      final t = (await entries(tester)).single;
      expect(t.paymentMethod, 'SPayLater');
      expect(t.paymentType, 'spaylater');
      expect(t.countsTowardCap, isFalse);
      expect(t.reference, '2612243ABCDEFG');
      expect(t.spentAt, '2026-12-24');
      await close(tester);
    });

    testWidgets('when the page does not say, Save asks until you pick', (tester) async {
      await open(tester, 'Kedai Contoh\nPayment Successful\nAmount Paid RM 30.00\nTo\nKedai Contoh');
      await tap(tester, find.text('Save RM 30.00'));
      expect(await entries(tester), isEmpty);
      expect(find.textContaining('How did you pay?'), findsOneWidget);
      await tap(tester, find.text('Sample Bank'));
      await tap(tester, find.text('Save RM 30.00'));
      expect((await entries(tester)).single.paymentMethod, 'Sample Bank');
      await close(tester);
    });

    testWidgets('nothing readable goes to Add entry', (tester) async {
      await open(tester, 'hello');
      expect(find.text('By hand'), findsOneWidget);
      expect(find.textContaining('Could not read that screenshot'), findsOneWidget);
      await close(tester);
    });
  });
}
