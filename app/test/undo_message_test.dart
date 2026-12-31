import 'package:cukup/core/time.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/features/activity_page.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

void main() {
  testWidgets('the Deleted message offers Undo, then closes by itself', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]);
      await db.saveTxn(TxnsCompanion.insert(id: 'lunch-1', spentAt: todayKL(), merchant: 'Lunch', amountCents: 900, categoryId: 1, paymentType: 'cash', createdAt: nowIso(), updatedAt: nowIso()), const []);
    });
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), syncProvider.overrideWith(_FakeSync.new)],
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: ActivityPage())),
    ));
    await settle();
    await tester.drag(find.text('Lunch'), const Offset(-700, 0));
    await settle();
    expect(find.text('Deleted Lunch'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Deleted Lunch'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
