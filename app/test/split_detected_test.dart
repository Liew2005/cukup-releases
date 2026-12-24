import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/forced_cards.dart';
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

final _paid = Detected(id: 'n1', at: DateTime.utc(2026, 12, 17, 4).millisecondsSinceEpoch, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: 6145, shop: 'Contoh Mart Sdn Bhd');

Detected _more(String id, int cents) => Detected(id: id, at: DateTime.utc(2026, 12, 17, 5).millisecondsSinceEpoch, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: cents, shop: 'Shop $id');

/// Lets calls to the Android side get their (empty) answer, then the screens catch up.
Future<void> _settle(WidgetTester tester, {Duration step = const Duration(milliseconds: 300)}) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(step);
  }
}

Future<(AppDatabase, _FakeDetected)> _pump(WidgetTester tester, String location, {Object? extra, bool settle = true}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
  final detected = _FakeDetected([_paid, _more('n2', 750), _more('n3', 900)]);
  final router = GoRouter(initialLocation: location, initialExtra: extra, routes: [
    GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Home'))),
    GoRoute(path: ForcedCards.listPath, builder: (_, _) => const WaitingPage()),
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
  if (settle) await tester.pumpAndSettle();
  return (db, detected);
}

/// Drift closes its watched queries on a short timer: let it run before the test ends.
Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('a discount is spread over the bill instead of landing on you', (tester) async {
    final receipt = ParsedReceipt(merchant: 'Village Park', items: [ParsedItem('Nasi lemak', 3000), ParsedItem('Teh tarik', 3000), ParsedItem('Member discount', -1000)], totalCents: 5000, confidence: 0.9, via: 'ai');
    final (db, _) = await _pump(tester, '/review', extra: receipt);
    expect(find.text('Discount'), findsOneWidget);
    expect(find.text('-RM 10.00'), findsOneWidget);
    expect(find.textContaining('Check the quantities'), findsNothing);
    await tester.tap(find.byType(Checkbox).last); // not my drink
    await tester.pumpAndSettle();
    final save = find.text('Save RM 25.00');
    await tester.scrollUntilVisible(save, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 500)); // the duplicate check and the location each take a moment
    }

    final t = (await db.allTxns()).single;
    expect(t.amountCents, 2500);
    expect((await db.getItems(t.id)).every((i) => i.priceCents >= 0), isTrue);
    await _end(tester);
  });

  testWidgets('Split bill from a payment: Check and save starts from what you paid and saves as that payment', (tester) async {
    final receipt = ParsedReceipt(merchant: 'Village Park', items: [ParsedItem('Nasi lemak', 3000), ParsedItem('Teh tarik', 3000)], totalCents: 6000, confidence: 0.9, via: 'ai');
    final (db, detected) = await _pump(tester, '/review?det=n1', extra: receipt);

    expect(find.text('Village Park'), findsOneWidget); // the receipt's name beats the payee's
    expect(find.textContaining('The receipt says RM 60.00 but you paid RM 61.45'), findsOneWidget);

    final save = find.textContaining('Save RM');
    await tester.scrollUntilVisible(save, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(save);
    await _settle(tester); // the same-payment check reads the entries first

    final t = await db.getTxn('det-n1');
    expect(t, isNotNull, reason: 'saved under the detection\'s fixed id');
    expect(t!.receiptTotalCents ?? t.amountCents, 6145);
    expect(detected.finished, ['n1']);
    expect(find.text('Home'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('a payment that cannot be found is never split into a second, separate entry', (tester) async {
    await _pump(tester, '/review?det=gone', extra: ParsedReceipt(merchant: 'KFC', items: [ParsedItem('Set A', 2000)], totalCents: 2000, confidence: 0.9, via: 'ai'), settle: false);
    await _settle(tester, step: const Duration(seconds: 1));
    await _settle(tester);
    expect(find.text('Could not find this payment'), findsOneWidget);
    expect(find.textContaining('Save RM'), findsNothing);
    await _end(tester);
  });

  testWidgets('with another payment waiting, answering one card opens the next', (tester) async {
    await _pump(tester, '/');
    final context = tester.element(find.text('Home'));
    final cards = ProviderScope.containerOf(context).read(forcedCardsProvider);
    GoRouter.of(context).push(cards.arrived(['n1', 'n2'])!);
    await tester.pumpAndSettle();
    expect(find.text('RM 61.45'), findsNothing); // the amount is in the field
    expect(find.widgetWithText(TextField, '61.45'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Later (ask again in 10 min)'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Later (ask again in 10 min)'));
    await _settle(tester);
    expect(find.widgetWithText(TextField, '7.50'), findsOneWidget);
    expect(cards.waiting, ['n2']);
    await _end(tester);
  });

  testWidgets('three or more waiting come as one list, with Later for all', (tester) async {
    await _pump(tester, '/');
    final context = tester.element(find.text('Home'));
    final cards = ProviderScope.containerOf(context).read(forcedCardsProvider);
    GoRouter.of(context).push(cards.arrived(['n1', 'n2', 'n3'])!);
    await _settle(tester);
    expect(find.text('You made 3 payments. Save them?'), findsOneWidget);
    await tester.tap(find.text('Later for all (ask again in 10 min)'));
    await _settle(tester);
    expect(find.text('Home'), findsOneWidget);
    expect(cards.isOpen, isFalse);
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
