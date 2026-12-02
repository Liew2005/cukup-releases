import 'package:cukup/core/pay_notif.dart';
import 'package:cukup/data/detected.dart';
import 'package:cukup/features/confirm_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real controller reads the phone's inbox and database; this one just holds a list.
class _FakeDetected extends DetectedController {
  _FakeDetected(this.items);
  final List<Detected> items;
  @override
  List<Detected> build() => items;
  @override
  Future<void> dismiss(Detected d) async => state = [for (final x in state) if (x.id != d.id) x];
}

List<Detected> _payments(int n) => [
      for (var i = 0; i < n; i++)
        Detected(id: 'n$i', at: 1764547200000 - i * 60000, app: 'TNG eWallet', kind: 'wallet', title: 'Payment', text: '', cents: 100 * (i + 1), shop: 'Shop $i'),
    ];

Future<void> _pump(WidgetTester tester, List<Detected> list) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [detectedProvider.overrideWith(() => _FakeDetected(list))],
    child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: DetectedCard()))),
  ));
}

void main() {
  testWidgets('five on the card, and Show all opens every one', (tester) async {
    await _pump(tester, _payments(7));
    expect(find.text('Save'), findsNWidgets(5));
    expect(find.text('Show all 7'), findsOneWidget);

    await tester.tap(find.text('Show all 7'));
    await tester.pumpAndSettle();
    final sheet = find.byType(DraggableScrollableSheet);
    expect(find.text('Did you pay these? (7)'), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Save')), findsNWidgets(7));
    expect(find.descendant(of: sheet, matching: find.textContaining('Shop 6')), findsOneWidget);
  });

  testWidgets('a deleted payment leaves the sheet, and the sheet closes when none are left', (tester) async {
    await _pump(tester, _payments(6));
    await tester.tap(find.text('Show all 6'));
    await tester.pumpAndSettle();
    final sheet = find.byType(DraggableScrollableSheet);
    await tester.tap(find.descendant(of: sheet, matching: find.byTooltip('Delete, do not log it')).first);
    await tester.pumpAndSettle();
    expect(find.text('Did you pay these? (5)'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.descendant(of: sheet, matching: find.byTooltip('Delete, do not log it')).first);
      await tester.pumpAndSettle();
    }
    expect(sheet, findsNothing);
    expect(find.text('Show all 6'), findsNothing);
  });

  testWidgets('five or fewer: no Show all', (tester) async {
    await _pump(tester, _payments(5));
    expect(find.textContaining('Show all'), findsNothing);
  });
}
