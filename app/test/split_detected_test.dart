import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/data/receipt_models.dart';
import 'package:cukup/features/confirm_sheet.dart';
import 'package:cukup/features/review_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Stand-ins: no phone inbox, no server, no ledger file.
class _FakeDetected extends DetectedController {
  _FakeDetected(this.items);
  final List<Detected> items;
  final finished = <String>[];
  @override
  List<Detected> build() => items;
  @override
  Future<bool> refresh({bool sync = true}) async => false;
  @override
  Future<void> finishElsewhere(Detected d) async {
    finished.add(d.id);
    state = [for (final x in state) if (x.id != d.id) x];
  }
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
  @override
  Future<void> saveSplit(String txnId, Map<String, dynamic>? split, List<Debt> debts) async {}
}

final _paid = Detected(id: 'n1', at: DateTime.utc(2026, 12, 17, 4).millisecondsSinceEpoch, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: 6145, shop: 'QL Maxincome Sdn Bhd');

Future<(AppDatabase, _FakeDetected)> _pump(WidgetTester tester, String location, {Object? extra}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
  final detected = _FakeDetected([_paid]);
  final router = GoRouter(initialLocation: location, initialExtra: extra, routes: [
    GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Home'))),
    GoRoute(path: '/review', builder: (_, s) => ReviewPage(parsed: s.extra as ParsedReceipt?, detectionId: s.uri.queryParameters['det'])),
    GoRoute(path: '/confirm/:id', builder: (_, s) => ConfirmPage(id: s.pathParameters['id']!, forced: s.uri.queryParameters['forced'] == '1')),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dbProvider.overrideWithValue(db),
      detectedProvider.overrideWith(() => detected),
      syncProvider.overrideWith(_FakeSync.new),
      ledgerProvider.overrideWith(_FakeLedger.new),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return (db, detected);
}

/// Drift closes its watched queries on a short timer: let it run before the test ends.
Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('Split bill from a payment: Check and save starts from what you paid and saves as that payment', (tester) async {
    final receipt = ParsedReceipt(merchant: 'Village Park', items: [ParsedItem('Nasi lemak', 3000), ParsedItem('Teh tarik', 3000)], totalCents: 6000, confidence: 0.9, via: 'ai');
    final (db, detected) = await _pump(tester, '/review?det=n1', extra: receipt);

    expect(find.text('Village Park'), findsOneWidget); // the receipt's name beats the payee's
    expect(find.textContaining('The receipt says RM 60.00 but you paid RM 61.45'), findsOneWidget);

    final save = find.textContaining('Save RM');
    await tester.scrollUntilVisible(save, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final t = await db.getTxn('det-n1');
    expect(t, isNotNull, reason: 'saved under the detection\'s fixed id');
    expect(t!.receiptTotalCents ?? t.amountCents, 6145);
    expect(detected.finished, ['n1']);
    expect(find.text('Home'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('Opened by itself after a payment: full screen, Back does nothing, Split bill and Later are offered', (tester) async {
    await _pump(tester, '/confirm/n1?forced=1');
    expect(find.text('You just paid. Save it?'), findsOneWidget);
    expect(find.text('Split bill: scan the receipt'), findsOneWidget);
    expect(find.text('Later (ask again in 10 min)'), findsOneWidget);
    expect(find.byTooltip('Decide later'), findsNothing);
    expect(tester.widget<PopScope>(find.byType(PopScope).first).canPop, isFalse);
    await _end(tester);
  });

  testWidgets('Opened from the Home card: no Later, but Split bill is there too', (tester) async {
    await _pump(tester, '/confirm/n1');
    expect(find.text('Save this payment?'), findsOneWidget);
    expect(find.text('Split bill: scan the receipt'), findsOneWidget);
    expect(find.text('Later (ask again in 10 min)'), findsNothing);
    await _end(tester);
  });
}
