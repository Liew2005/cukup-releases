import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cukup/core/data_check.dart';
import 'package:cukup/core/guards.dart';
import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/nudges.dart';
import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/api.dart';
import 'package:cukup/data/app_lock.dart';
import 'package:cukup/data/camera.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/data/new_cards.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/data/receipt_models.dart';
import 'package:cukup/data/receipt_photos.dart';
import 'package:cukup/data/scan_service.dart';
import 'package:cukup/data/updater.dart';
import 'package:cukup/features/add_page.dart';
import 'package:cukup/features/check_page.dart';
import 'package:cukup/features/confirm_sheet.dart';
import 'package:cukup/features/lock_gate.dart';
import 'package:cukup/features/review_page.dart';
import 'package:cukup/features/update_tile.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

// Every problem found in the check of 24 December 2026, kept from coming back.

String _iso([Duration ago = Duration.zero]) => DateTime.now().toUtc().subtract(ago).toIso8601String();
String _kl([Duration ago = Duration.zero]) => DateTime.now().toUtc().subtract(ago).add(const Duration(hours: 8)).toIso8601String().substring(0, 10);

TxnsCompanion _row(String id, String shop, int cents, {Duration ago = Duration.zero, String source = 'quick', int? bill}) => TxnsCompanion.insert(
    id: id, spentAt: _kl(ago), merchant: shop, amountCents: cents, receiptTotalCents: Value(bill), categoryId: 1, paymentType: 'ewallet', source: Value(source), createdAt: _iso(ago), updatedAt: _iso(ago));

Detected _paid(String id, int cents, {Duration ago = Duration.zero}) =>
    Detected(id: id, at: DateTime.now().subtract(ago).millisecondsSinceEpoch, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: cents, shop: 'Kedai Kopi')
      ..lat = 3.0
      ..lng = 101.7;

class _Api extends ApiClient {
  _Api() : super(AuthStore(), onUnauthorized: () {});
  int cardError = 0;
  final cards = <String>[];
  List<Map<String, dynamic>> rows = [];
  Set<String> photos = {};
  @override
  Future<int> addPaymentMethod(Map<String, dynamic> body) async {
    if (cardError != 0) throw ApiException(cardError == -1 ? 0 : cardError, 'x', 'x');
    cards.add(body['name'] as String);
    return cards.length;
  }

  @override
  Future<bool?> totpRequired() async => false;
  @override
  Future<Map<String, dynamic>?> syncAll({String? since, String? ledgerAt}) async => {'transactions': rows};
  @override
  Future<Set<String>?> photoIds() async => photos;
}

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

class _FakeLedger extends LedgerController {
  _FakeLedger({this.broken = false});
  final bool broken;
  @override
  Ledger build() => Ledger(friends: [Friend(id: 'f1', name: 'Amy')]);
  @override
  Future<void> saveSplit(String txnId, Map<String, dynamic>? split, List<Debt> debts) async {
    if (broken) throw StateError('disk full');
  }
}

/// Payments waiting for an answer, without the listener's file.
class _Waiting extends DetectedController {
  _Waiting(this.first);
  final List<Detected> first;
  @override
  List<Detected> build() => first;
  @override
  Future<bool> reload({bool sync = true}) async => false;
}

class _Auth extends AuthController {
  @override
  AuthStatus build() => AuthStatus.signedIn;
  @override
  Future<void> login(String password, {String? code}) async {
    if (password != 'right') throw ApiException(401, 'x', 'x');
  }
}

class _Scans extends ScanService {
  _Scans(super.api);
  @override
  Future<ParsedReceipt> scan(String imagePath, {bool payment = false}) async => ParsedReceipt(merchant: 'Read from $imagePath', items: [], totalCents: 900, confidence: 0.9, via: 'ai');
}

void main() {
  late AppDatabase db;
  late _Api api;
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('cukup-241');
    api = _Api();
  });
  tearDown(() {
    detectedHeadless = false;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  void folder() => TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// With CUKUP_SHOTS set to a folder, screens are also drawn there with the real fonts.
  final shots = Platform.environment['CUKUP_SHOTS'];
  Future<void> fonts(WidgetTester tester) => tester.runAsync(() async {
        Future<ByteData> read(String path) async => ByteData.view((await File(path).readAsBytes()).buffer);
        final jakarta = FontLoader('PlusJakartaSans');
        for (final f in ['400Regular', '600SemiBold', '800ExtraBold']) {
          jakarta.addFont(read('assets/fonts/PlusJakartaSans_$f.ttf'));
        }
        await jakarta.load();
        if (shots != null) await (FontLoader('MaterialIcons')..addFont(read('C:/src/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'))).load();
      });
  Future<void> shot(WidgetTester tester, String name) async {
    if (shots == null) return;
    await tester.runAsync(() async {
      final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot'))).toImage(pixelRatio: 1.6);
      await File('$shots/$name.png').writeAsBytes((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester tester, String at, {Object? extra, List<TxnsCompanion> rows = const [], List<Detected> waiting = const [], bool brokenLedger = false}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    folder();
    await fonts(tester);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
      for (final r in rows) {
        await db.saveTxnFromServer(r, const []);
      }
    });
    final router = GoRouter(initialLocation: '/', routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Column(children: [Text('Home'), DetectedCard()]))),
      GoRoute(path: '/add', builder: (_, _) => const AddPage()),
      GoRoute(path: '/check', builder: (_, _) => const CheckPage()),
      GoRoute(path: '/review', builder: (_, s) => ReviewPage(parsed: s.extra as ParsedReceipt?)),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
        syncProvider.overrideWith(_FakeSync.new),
        ledgerProvider.overrideWith(() => _FakeLedger(broken: brokenLedger)),
        detectedProvider.overrideWith(() => _Waiting(waiting)),
        updateProvider.overrideWith((ref) async => null),
      ],
      child: RepaintBoundary(key: const Key('shot'), child: MaterialApp.router(routerConfig: router, theme: buildTheme(), debugShowCheckedModeBanner: false)),
    ));
    if (at != '/') router.push(at, extra: extra);
    await settle(tester);
  }

  Future<List<Txn>> entries(WidgetTester tester) async => (await tester.runAsync(() => db.watchTxns().first))!;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
    await tester.runAsync(db.close);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    if (find.text(text).evaluate().isEmpty) await tester.scrollUntilVisible(find.text(text), 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text(text).last);
    await tester.pump();
    await tester.tap(find.text(text).last);
    await settle(tester);
  }

  ParsedReceipt receipt({int cents = 1250}) => ParsedReceipt(merchant: 'Kopitiam', date: _kl(), items: [ParsedItem('Rice', cents)], totalCents: cents, confidence: 0.9, via: 'ai');

  group('1. the same payment logged twice', () {
    test('found by amount and time, whatever the shop is called', () async {
      final mem = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(mem.close);
      for (final r in [
        _row('mine', 'Kedai Contoh', 320, ago: const Duration(minutes: 30)),
        _row('split', 'Dinner', 1000, bill: 4000),
        _row('late', 'Old', 700, ago: const Duration(hours: 3)),
        _row('rent', 'Rent', 50000, source: 'recurring'),
        _row('det-x', 'Noticed', 888, source: 'import'),
      ]) {
        await mem.saveTxnFromServer(r, const []);
      }
      final all = await mem.watchTxns().first;
      Txn? look(int cents, {bool detected = true}) => findSameNow(all, cents: cents, at: DateTime.now(), date: _kl(), detected: detected);
      expect(look(320)?.id, 'mine');
      expect(look(4000)?.id, 'split', reason: 'the bank reports the whole bill, not your share');
      expect(look(700), isNull, reason: 'more than two hours ago');
      expect(look(50000), isNull, reason: 'a repeating entry is not something you logged now');
      expect(look(888), isNull, reason: 'two noticed payments are two payments');
      expect(look(888, detected: false)?.id, 'det-x');
      expect(findWaiting([_paid('a', 320, ago: const Duration(hours: 3)), _paid('b', 320)], cents: 320, at: DateTime.now(), date: _kl())?.id, 'b');
    });

    testWidgets('Save on Home asks, and Same payment keeps only yours', (tester) async {
      await open(tester, '/', rows: [_row('mine', 'Kedai Contoh', 1250)], waiting: [_paid('n1', 1250)]);
      await tapText(tester, 'Save');
      await shot(tester, 'same');
      expect(find.text('Is this the same payment?'), findsOneWidget);
      await tapText(tester, 'Same payment');
      final all = await entries(tester);
      expect(all.map((t) => t.id), ['mine']);
      expect(all.single.lat, 3.0, reason: 'it gets the place the notification had');
      expect(find.text('Did you pay this?'), findsNothing);
      await close(tester);
    });

    testWidgets('Different, save both saves both', (tester) async {
      await open(tester, '/', rows: [_row('mine', 'Kedai Contoh', 1250)], waiting: [_paid('n1', 1250)]);
      await tapText(tester, 'Save');
      await tapText(tester, 'Different, save both');
      expect((await entries(tester)).map((t) => t.id).toSet(), {'mine', 'det-n1'});
      await close(tester);
    });

    testWidgets('scanning what is still waiting takes it off the list', (tester) async {
      await open(tester, '/review', extra: receipt(), waiting: [_paid('n1', 1250)]);
      await tapText(tester, 'Save RM 12.50');
      expect(find.textContaining('Cukup noticed RM 12.50'), findsOneWidget);
      await tapText(tester, 'Same payment');
      expect((await entries(tester)).length, 1);
      expect(find.text('Did you pay this?'), findsNothing);
      await close(tester);
    });

    testWidgets('a different amount is not asked about', (tester) async {
      await open(tester, '/review', extra: receipt(cents: 1300), waiting: [_paid('n1', 1250)]);
      await tapText(tester, 'Save RM 13.00');
      expect(find.byType(AlertDialog), findsNothing);
      expect((await entries(tester)).length, 1);
      expect(find.text('Did you pay this?'), findsOneWidget);
      await close(tester);
    });

    test('Save on the banner waits for an answer instead of logging it again, and is asked about once', () async {
      folder();
      detectedHeadless = true;
      final mem = AppDatabase.forTesting(NativeDatabase.memory());
      final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(mem), apiProvider.overrideWithValue(api), syncProvider.overrideWith(_FakeSync.new)]);
      addTearDown(() async {
        c.dispose();
        await mem.close();
      });
      await mem.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
      await mem.saveTxnFromServer(_row('mine', 'Kedai Contoh', 1250), const []);
      final t = DateTime.now().millisecondsSinceEpoch;
      String pay(String id, int cents) => '${jsonEncode({'k': 'pay', 'id': id, 't': t, 'app': 'CIMB', 'kind': 'bank', 'title': 'x', 'text': 'x', 'cents': cents})}\n${jsonEncode({'k': 'act', 'id': id, 'a': 'save', 'via': 'banner', 't': t})}\n';
      await File('${dir.path}/detected.jsonl').writeAsString(pay('n1', 1250) + pay('n2', 990));
      final d = c.read(detectedProvider.notifier);
      await d.refresh(sync: false);
      expect(await mem.getTxn('det-n1'), isNull);
      expect(await mem.getTxn('det-n2'), isNotNull, reason: 'the other one is saved as always');
      expect(c.read(detectedProvider).map((x) => x.id), ['n1']);
      expect(d.sameAs(c.read(detectedProvider).single)?.id, 'mine');
      expect((await d.untold()).map((x) => x.$1.id), ['n1']);
      await d.refresh(sync: false);
      expect(await d.untold(), isEmpty);
      await d.save(c.read(detectedProvider).single); // "Different, save both"
      expect(await mem.getTxn('det-n1'), isNotNull);
      await d.refresh(sync: false);
      expect(c.read(detectedProvider), isEmpty);
    });
  });

  group('2. a scan is not lost', () {
    testWidgets('leaving Check and save asks first', (tester) async {
      await open(tester, '/review', extra: receipt());
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tapText(tester, 'Stay here');
      expect(find.byType(ReviewPage), findsOneWidget);
      await tester.binding.handlePopRoute(); // the phone's back button
      await settle(tester);
      await tapText(tester, 'Leave');
      expect(find.byType(ReviewPage), findsNothing);
      await close(tester);
    });

    test('a photo taken just before Android closed the app goes on to where it was meant for', () async {
      final mem = AppDatabase.forTesting(NativeDatabase.memory());
      String? lost = 'shot.jpg';
      final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(mem), apiProvider.overrideWithValue(api), lostPhotoProvider.overrideWithValue(() async => lost), scanServiceProvider.overrideWithValue(_Scans(api))]);
      addTearDown(() async {
        c.dispose();
        await mem.close();
      });
      final went = <String>[];
      Object? got;
      Future<void> start() => c.read(recoverPhotoProvider)((r, {extra}) {
            went.add(r);
            got = extra;
          });
      await start();
      expect(went, isEmpty, reason: 'the camera was not open');

      // closed with the camera open: the note is still there at the next start
      rememberCamera(mem, 'split:n1', () => Future<void>.delayed(const Duration(days: 1))).ignore();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await start();
      expect(went, ['/review?det=n1']);
      expect((got as ParsedReceipt).merchant, 'Read from shot.jpg');
      await start();
      expect(went.length, 1, reason: 'only once');

      await rememberCamera(mem, 'scan', () async => null); // came back normally
      await start();
      expect(went.length, 1);
    });
  });

  test('3. a new card that could not be added is added later', () async {
    final mem = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(mem.close);
    await rememberCard(mem, 'Sample Fuel Visa', 'credit_card');
    api.cardError = -1; // offline
    expect(await addWaitingCards(mem, api), isFalse);
    api.cardError = 0;
    expect(await addWaitingCards(mem, api), isTrue);
    expect(api.cards, ['Sample Fuel Visa']);
    expect(await addWaitingCards(mem, api), isFalse, reason: 'done');

    await rememberCard(mem, 'Refused Card', 'debit');
    api.cardError = 400;
    await addWaitingCards(mem, api);
    api.cardError = 0;
    expect(await addWaitingCards(mem, api), isFalse, reason: 'a card the server will never take is not tried forever');
  });

  testWidgets('4. an update check that failed does not say you have the latest version', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [appVersionProvider.overrideWith((ref) async => const AppVersion('2.4.1', 20)), updateProvider.overrideWith((ref) => throw UpdateCheckFailed(updateProblem(502)))],
      retry: (_, _) => null,
      child: const MaterialApp(home: Scaffold(body: UpdateTile())),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not check for updates. Your server could not get the build'), findsOneWidget);
    expect(find.textContaining('latest version'), findsNothing);
  });

  test('5. the evening reminder is set for the coming week, not one evening', () {
    // 24 December 2026 is a Thursday
    expect(nudgeDays(today: '2026-12-24', skipToday: false, sundayTaken: true), ['2026-12-24', '2026-12-25', '2026-12-26', '2026-12-28', '2026-12-29', '2026-12-30']);
    expect(nudgeDays(today: '2026-12-24', skipToday: true, sundayTaken: false).first, '2026-12-25');
    expect(nudgeDays(today: '2026-12-24', skipToday: true, sundayTaken: false).length, 6);
  });

  test('7. undoing a delete brings the photo upload back', () async {
    folder();
    final mem = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(mem.close);
    await mem.saveTxnFromServer(_row('p1', 'Kopitiam', 500), const []);
    Directory('${dir.path}/receipts').createSync();
    File('${dir.path}/receipts/p1.jpg').writeAsBytesSync([1]);
    await mem.softDelete('p1');
    await undoDelete(mem, 'p1');
    expect([for (final o in await mem.pendingOpsInOrder()) '${o.entityId} ${o.op}'], ['p1 put', 'img:p1 put']);
  });

  testWidgets('8. the Cukup password opens the lock when the phone cannot', (tester) async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() => db.setKv('local.app_lock', '1'));
    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), apiProvider.overrideWithValue(api), syncProvider.overrideWith(_FakeSync.new), authProvider.overrideWith(_Auth.new)],
      child: RepaintBoundary(key: const Key('shot'), child: MaterialApp(theme: buildTheme(), debugShowCheckedModeBanner: false, home: const Scaffold(body: Text('Your entries')), builder: (_, child) => LockGate(child: child!))),
    ));
    await fonts(tester);
    await settle(tester);
    expect(find.text('Cukup is locked'), findsOneWidget);
    await tapText(tester, 'Use my Cukup password');
    await tester.enterText(find.byType(TextField), 'wrong');
    await tapText(tester, 'Unlock with password');
    await shot(tester, 'lock');
    expect(find.text('Wrong password.'), findsOneWidget);
    expect(find.text('Cukup is locked'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'right');
    await tapText(tester, 'Unlock with password');
    expect(find.text('Cukup is locked'), findsNothing);
    final c = ProviderScope.containerOf(tester.element(find.text('Your entries')));
    expect(c.read(appLockProvider).enabled, isTrue, reason: 'it locks again next time');
    await close(tester);
  });

  testWidgets('10. when only the split fails, it says the entry was saved', (tester) async {
    await open(tester, '/review', extra: receipt(cents: 2000), brokenLedger: true);
    await tapText(tester, 'Amy');
    final save = find.textContaining(RegExp(r'^Save RM'));
    await tester.scrollUntilVisible(save, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(save);
    await settle(tester);
    expect((await entries(tester)).length, 1);
    expect(find.textContaining('but not what your friends owe'), findsOneWidget);
    expect(find.textContaining('Nothing was changed'), findsNothing);
    await close(tester);
  });

  group('Check my data', () {
    test('finds what is missing on either side, and leaves what is waiting alone', () async {
      final mem = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(mem.close);
      for (final r in [_row('same', 'A', 100), _row('gone', 'B', 200), _row('newer', 'C', 300), _row('queued', 'D', 400), _row('scan1', 'E', 500, source: 'scan'), _row('scan2', 'F', 600, source: 'scan')]) {
        await mem.saveTxnFromServer(r, const []);
      }
      final local = await mem.allTxns();
      Map<String, dynamic> there(String id, {String? at, String? deleted}) => {'id': id, 'updated_at': at ?? local.firstWhere((t) => t.id == id).updatedAt, 'deleted_at': deleted};
      final c = compareData(
        local: local,
        server: [there('same'), there('newer', at: '2020-01-01T00:00:00.000Z'), there('scan1'), there('scan2'), there('other', at: _iso()), there('old', at: _iso(), deleted: _iso())],
        photosHere: {'same', 'scan1', 'queued'},
        photosThere: {'scan1'},
        waiting: {'queued', 'img:queued'},
      );
      expect(c.entries, 6);
      expect(c.notOnServer.map((t) => t.id).toSet(), {'gone', 'newer'});
      expect(c.notHere, 1, reason: 'one deleted on the server and never seen here is not missing');
      expect(c.photosNotOnServer, ['same']);
      expect(c.scansWithoutPhoto!.map((t) => t.id), ['scan2']);
      expect(c.needsFix, isTrue);
    });

    testWidgets('shows a possible double until you say they are different', (tester) async {
      final rows = [_row('det-1', 'Restoran Contoh', 320, source: 'import'), _row('mine', 'Kedai Contoh', 320)];
      await open(tester, '/', rows: rows);
      await tester.runAsync(() async => api.rows = [for (final t in await db.allTxns()) {'id': t.id, 'updated_at': t.updatedAt, 'deleted_at': null}]);
      GoRouter.of(tester.element(find.text('Home'))).push('/check');
      await settle(tester);
      await shot(tester, 'check');
      expect(find.textContaining('All 2 entries are there'), findsOneWidget);
      expect(find.textContaining('Restoran Contoh'), findsOneWidget);
      await tapText(tester, 'They are different');
      expect(find.textContaining('Restoran Contoh'), findsNothing);
      expect(find.text('None found'), findsOneWidget);
      await close(tester);
    });
  });
}
