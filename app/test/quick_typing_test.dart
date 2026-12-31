import 'package:cukup/data/db.dart';
import 'package:cukup/data/providers.dart';
import 'package:cukup/features/quick_page.dart';
import 'package:cukup/theme/theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSync extends SyncController {
  @override
  SyncState build() => const SyncState();
  @override
  Future<void> run() async {}
}

void main() {
  testWidgets('the amount can be typed, but not while the cursor is in a text box', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() => db.replaceCategories([CategoriesCompanion.insert(id: const Value(1), name: 'Food', kind: 'spend')]));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db), syncProvider.overrideWith(_FakeSync.new)],
      child: MaterialApp(theme: buildTheme(), home: const QuickPage()),
    ));
    await settle();
    for (final k in [LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit2, LogicalKeyboardKey.backspace]) {
      await tester.sendKeyEvent(k);
    }
    await tester.pump();
    expect(find.text('RM 47'), findsOneWidget);
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
    await tester.pump();
    expect(find.text('RM 47'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
    await tester.runAsync(db.close);
  });
}
