import 'dart:async';

import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/features/confirm_sheet.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final _paid = Detected(id: 'n1', at: DateTime.utc(2026, 12, 23, 4).millisecondsSinceEpoch, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: 1250, shop: 'Mixue Kajang');

/// Reads the inbox the way the real one would, but from memory: the payment shows up from the [appearsOn]th read.
class _SlowInbox extends DetectedController {
  _SlowInbox({this.appearsOn = 1, this.answered = false});
  final int appearsOn;
  final bool answered;
  int reads = 0;
  Completer<void>? gate; // holds a read open, to test waiting on it
  @override
  List<Detected> build() => const [];
  @override
  Future<bool> reload({bool sync = true}) async {
    reads++;
    if (gate != null) await gate!.future;
    if (reads >= appearsOn && !answered) state = [_paid];
    return false;
  }

  @override
  Future<bool> isAnswered(String id) async => answered;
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

Future<void> _pump(WidgetTester tester, _SlowInbox inbox) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
  final router = GoRouter(initialLocation: '/confirm/n1?forced=1', routes: [
    GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Home'))),
    GoRoute(path: '/confirm/:id', builder: (_, s) => ConfirmPage(id: s.pathParameters['id']!, forced: s.uri.queryParameters['forced'] == '1')),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [dbProvider.overrideWithValue(db), detectedProvider.overrideWith(() => inbox), syncProvider.overrideWith(_FakeSync.new), ledgerProvider.overrideWith(_FakeLedger.new)],
    child: MaterialApp.router(routerConfig: router),
  ));
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  test('a second refresh while one is running waits for it instead of returning at once', () async {
    final container = ProviderContainer(overrides: [detectedProvider.overrideWith(() => _SlowInbox()..gate = Completer())]);
    addTearDown(container.dispose);
    final c = container.read(detectedProvider.notifier) as _SlowInbox;
    final first = c.refresh();
    final second = c.refresh();
    expect(identical(first, second), isTrue);
    c.gate!.complete();
    await second;
    expect(c.reads, 1);
    expect(container.read(detectedProvider).single.id, 'n1'); // the waiting caller sees the new payment
    c.gate = null;
    await c.refresh();
    expect(c.reads, 2); // once finished, the next refresh reads again
  });

  testWidgets('the card waits for a payment that is still landing instead of saying it was dealt with', (tester) async {
    final inbox = _SlowInbox(appearsOn: 3);
    await _pump(tester, inbox);
    await tester.pump();
    expect(find.text('Loading this payment…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('You just paid. Save it?'), findsOneWidget);
    expect(find.text('Already dealt with'), findsNothing);
    await _end(tester);
  });

  testWidgets('Already dealt with only when it really was saved or deleted', (tester) async {
    await _pump(tester, _SlowInbox(answered: true));
    await tester.pumpAndSettle();
    expect(find.text('Already dealt with'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('never found and never answered: it says so instead of claiming it was dealt with', (tester) async {
    await _pump(tester, _SlowInbox(appearsOn: 99));
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(find.text('Could not find this payment'), findsOneWidget);
    expect(find.text('Already dealt with'), findsNothing);
    await _end(tester);
  });
}
