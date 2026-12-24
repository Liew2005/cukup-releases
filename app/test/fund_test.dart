import 'package:cukup/core/app_state.dart';
import 'package:cukup/core/fund.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/features/fund_page.dart';
import 'package:cukup/features/sweep_cards.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

void main() {
  test('adds, take-outs and sweeps make the total; deleted and broken ones do not count', () {
    final lines = fundLines({
      'sweep.2026-12-14': '1500',
      'sweep.2026-12-07': '0',
      'fund.a': '{"c":20000,"d":"2026-12-24","n":"From salary"}',
      'fund.b': '{"c":-5000,"d":"2026-12-22"}',
      'fund.c': '{"x":1}',
      'fund.d': 'nonsense',
    });
    expect(lines.map((l) => l.key), ['fund.a', 'fund.b', 'sweep.2026-12-14']);
    expect(lines.last.date, '2026-12-20', reason: 'the Sunday of that week');
    expect(fundTotal(lines), 16500);
    expect(fundMovedIn(lines, '2026-12'), 15000, reason: 'sweeps are counted by the month review itself');
  });

  test('a deleted line stays deleted after a sync, also when another change was made meanwhile', () {
    expect(isSynced('fund.a'), isTrue);
    const added = '{"c":20000,"d":"2026-12-24"}';
    final merged = mergeState(local: {'fund.a': deletedFundValue('fund.a'), 'goal.name': 'Car'}, synced: {'fund.a': added}, remote: {'fund.a': added, 'fund.b': added});
    expect(fundLines(merged).map((l) => l.key), ['fund.b']);
  });

  testWidgets('add, take out, edit and delete, and never below zero', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.setKv('goal.name', 'Emergency fund');
      await db.setKv('goal.target_cents', '200000');
    });
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await settle();
    }

    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Padding(padding: EdgeInsets.all(20), child: GoalCard()))),
      GoRoute(path: '/fund', builder: (_, _) => const FundPage()),
    ]);
    await tester.pumpWidget(ProviderScope(overrides: [dbProvider.overrideWithValue(db), syncProvider.overrideWith(_FakeSync.new)], child: MaterialApp.router(routerConfig: router, theme: buildTheme())));
    await settle();
    expect(find.text('RM 0.00 of RM 2,000.00 saved'), findsOneWidget);

    await tap('Add money');
    await tester.enterText(find.byType(TextField).first, '200');
    await tap('Save');
    expect(find.text('RM 200.00 of RM 2,000.00 saved'), findsOneWidget);

    await tap('Take out');
    await tester.enterText(find.byType(TextField).first, '250');
    await tap('Save');
    expect(find.text('There is only RM 200.00 in it.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '50');
    await tap('Save');
    expect(find.text('RM 150.00 of RM 2,000.00 saved'), findsOneWidget);

    await tap('History');
    expect(find.text('+RM 200.00'), findsOneWidget);
    expect(find.text('-RM 50.00'), findsOneWidget);

    await tap('Added');
    await tap('Delete');
    expect(find.textContaining('More than that has been taken out'), findsOneWidget, reason: 'it would leave less than nothing');
    await tester.enterText(find.byType(TextField).first, '300');
    await tap('Save');
    expect(find.text('RM 250.00'), findsOneWidget);

    await tap('Taken out');
    await tap('Delete');
    expect(find.text('RM 300.00'), findsOneWidget);
    expect(find.text('-RM 50.00'), findsNothing);
    expect((await tester.runAsync(db.allTxns))!, isEmpty, reason: 'none of it is spending');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
