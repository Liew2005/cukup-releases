import 'dart:convert';
import 'dart:io';

import 'package:cukup/core/guards.dart';
import 'package:cukup/core/ledger.dart';
import 'package:cukup/data/api.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/data/receipt_models.dart';
import 'package:cukup/data/receipt_photos.dart';
import 'package:cukup/features/review_page.dart';
import 'package:cukup/features/txn_detail_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final _pixel = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

/// A server that has every photo in [photos].
class _Api extends ApiClient {
  _Api() : super(AuthStore(), onUnauthorized: () {});
  final photos = <String>{};
  @override
  Future<List<int>?> receipt(String txnId) async => photos.contains(txnId) ? _pixel : null;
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

TxnsCompanion _row(String id, String shop, int cents, {String day = '2026-12-23', String source = 'import'}) => TxnsCompanion.insert(
    id: id, spentAt: day, merchant: shop, amountCents: cents, categoryId: 1, paymentType: 'ewallet', source: Value(source), createdAt: '${day}T01:00:00.000Z', updatedAt: '${day}T01:00:00.000Z');

void main() {
  late AppDatabase db;
  late _Api api;
  late Directory dir;
  var made = 0;

  /// A shrunk photo as the scanner leaves it.
  String shot() => (File('${dir.path}/shrunk-${made++}.jpg')..writeAsBytesSync(_pixel)).path;
  bool kept(String id) => File('${dir.path}/receipts/$id.jpg').existsSync();

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(WidgetTester tester, String at, {Object? extra, List<TxnsCompanion> rows = const [], String? Function()? picks}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
      for (final r in rows) {
        await db.saveTxnFromServer(r, const []);
      }
    });
    final router = GoRouter(initialLocation: '/', routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('Home'))),
      GoRoute(path: '/txn/:id', builder: (_, s) => TxnDetailPage(id: s.pathParameters['id']!)),
      GoRoute(path: '/review', builder: (_, s) => ReviewPage(parsed: s.extra as ParsedReceipt?)),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
        syncProvider.overrideWith(_FakeSync.new),
        ledgerProvider.overrideWith(_FakeLedger.new),
        pickPhotoProvider.overrideWithValue((_) async => (path: picks?.call(), failed: picks == null)),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    router.push(at, extra: extra);
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
    await tester.runAsync(db.close);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    if (find.text(text).evaluate().isEmpty) await tester.scrollUntilVisible(find.text(text), 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text(text));
    await tester.pump();
    await tester.tap(find.text(text));
    await settle(tester);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cukup-photo');
    api = _Api();
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  const add = 'Add receipt photo (optional)';
  ParsedReceipt receipt(String? photo, {int cents = 6145}) => ParsedReceipt(merchant: 'Village Grocer', date: '2026-12-23', items: [ParsedItem('Rice', cents)], totalCents: cents, confidence: 0.9, via: 'ai')..photoPath = photo;

  testWidgets('a detected payment can get a photo, and lose it again without it coming back', (tester) async {
    await open(tester, '/txn/det-1', rows: [_row('det-1', 'Contoh Mart', 6145)], picks: shot);
    await tapText(tester, add);
    await tapText(tester, 'Take a photo');
    expect(kept('det-1'), isTrue);
    expect(find.text('Receipt photo'), findsOneWidget);
    expect([for (final o in (await tester.runAsync(db.pendingOpsInOrder))!) '${o.entityId} ${o.op}'], ['img:det-1 put']);

    api.photos.add('det-1'); // uploaded meanwhile
    await tapText(tester, 'Remove photo');
    await tapText(tester, 'Remove');
    expect(kept('det-1'), isFalse);
    expect(find.text(add), findsOneWidget);
    await close(tester);
  });

  testWidgets('backing out of the camera changes nothing; a photo that fails says so', (tester) async {
    await open(tester, '/txn/det-2', rows: [_row('det-2', 'Mixue', 800)], picks: () => null);
    await tapText(tester, add);
    await tapText(tester, 'Choose from gallery');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text(add), findsOneWidget);
    await close(tester);

    await open(tester, '/txn/det-3', rows: [_row('det-3', 'Mixue', 800)]);
    await tapText(tester, add);
    await tapText(tester, 'Choose from gallery');
    expect(find.textContaining('Could not keep that photo'), findsOneWidget);
    await close(tester);
  });

  testWidgets('scanning the receipt of a logged payment adds the photo to it, and no second entry', (tester) async {
    await open(tester, '/review', extra: receipt(shot()), rows: [_row('det-4', 'Contoh Mart Sdn Bhd', 6145)]);
    await tapText(tester, 'Save RM 61.45');
    expect(find.text('Is this the same payment?'), findsOneWidget); // the shop reads differently
    await tapText(tester, 'Add photo to that entry');
    expect(kept('det-4'), isTrue);
    expect((await tester.runAsync(() => db.watchTxns().first))!.length, 1);
    expect(find.byType(TxnDetailPage), findsOneWidget);
    await close(tester);
  });

  testWidgets('it can still be saved as a new entry, with the photo on the new one', (tester) async {
    await open(tester, '/review', extra: receipt(shot()), rows: [_row('det-5', 'Contoh Mart Sdn Bhd', 6145)]);
    await tapText(tester, 'Save RM 61.45');
    await tapText(tester, 'Save as a new entry');
    final all = (await tester.runAsync(() => db.watchTxns().first))!;
    expect(all.length, 2);
    expect(kept('det-5'), isFalse);
    expect(kept(all.firstWhere((t) => t.id != 'det-5').id), isTrue);
    await close(tester);
  });

  testWidgets('a photo that could not be kept is mentioned; the entry is saved all the same', (tester) async {
    await open(tester, '/review', extra: receipt(null));
    await tapText(tester, 'Save RM 61.45');
    expect(find.textContaining('the photo could not be kept'), findsOneWidget);
    expect((await tester.runAsync(() => db.watchTxns().first))!.length, 1);
    await close(tester);
  });

  test('the payment behind a receipt: same amount within a day, and only when there is one', () async {
    final mem = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(mem.close);
    for (final r in [_row('a', 'QL', 6145), _row('b', 'Old', 6145, day: '2026-12-20'), _row('c', 'Scan', 700, source: 'scan'), _row('d', 'Tea', 500), _row('e', 'Tea 2', 500)]) {
      await mem.saveTxnFromServer(r, const []);
    }
    final all = await mem.watchTxns().first;
    expect(findSamePayment(all, totalCents: 6145, date: '2026-12-24')?.id, 'a');
    expect(findSamePayment(all, totalCents: 700, date: '2026-12-23'), isNull, reason: 'a scan has its own photo');
    expect(findSamePayment(all, totalCents: 500, date: '2026-12-23'), isNull, reason: 'two candidates: do not guess');
  });

  testWidgets('an entry that has its photo is not offered another', (tester) async {
    Directory('${dir.path}/receipts').createSync();
    File('${dir.path}/receipts/det-6.jpg').writeAsBytesSync(_pixel);
    await open(tester, '/review', extra: receipt(shot()), rows: [_row('det-6', 'Contoh Mart Sdn Bhd', 6145)]);
    await tapText(tester, 'Save RM 61.45');
    expect(find.byType(AlertDialog), findsNothing);
    expect((await tester.runAsync(() => db.watchTxns().first))!.length, 2);
    await close(tester);
  });
}
