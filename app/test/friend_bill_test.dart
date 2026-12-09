import 'package:cukup/core/ledger.dart';
import 'package:cukup/core/time.dart';
import 'package:cukup/data/ledger.dart';
import 'package:cukup/features/friends_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real controller saves to the phone's database and syncs; this one only keeps the ledger in memory.
class _FakeLedger extends LedgerController {
  _FakeLedger(this.start);
  final Ledger start;
  @override
  Ledger build() => start;
  Ledger _next(void Function(Ledger l) change) {
    final l = Ledger(friends: [...state.friends], debts: [...state.debts], payments: [...state.payments], splits: {...state.splits});
    change(l);
    return l;
  }

  @override
  Future<void> addDebts(List<Debt> debts) async => state = _next((l) => l.debts.addAll(debts));
  @override
  Future<void> updateDebt(Debt d) async => state = _next((l) => l.replaceDebt(d));
  @override
  Future<void> deleteDebt(String id) async => state = _next((l) => l.debts.removeWhere((d) => d.id == id));
}

void main() {
  test('a bill added by hand counts, settles with a payment, and can be changed or removed', () {
    final l = Ledger(friends: [Friend(id: 'amy', name: 'Amy')]);
    l.debts.add(Debt(id: 'b1', friendId: 'amy', date: '2026-12-01', title: 'Parking', cents: 500, items: const ['Pavilion']));
    expect(l.balanceOf('amy'), 500);
    expect(reminderMessage(name: 'Amy', open: l.openDebts('amy')), contains('Parking: RM 5.00'));

    l.payments.add(Payment(id: 'p1', friendId: 'amy', date: '2026-12-02', cents: 500));
    expect(l.openDebts('amy').single.settled, isTrue);

    expect(l.replaceDebt(Debt(id: 'b1', friendId: 'amy', date: '2026-12-01', title: 'Parking', cents: 800)), isTrue);
    expect(l.balanceOf('amy'), 300);
    expect(l.openDebts('amy').single.leftCents, 300);
    expect(l.replaceDebt(Debt(id: 'nope', friendId: 'amy', date: '2026-12-01', title: 'x', cents: 1)), isFalse);

    l.debts.removeWhere((d) => d.id == 'b1');
    expect(l.balanceOf('amy'), -500); // what they paid is now credit
  });

  testWidgets('Add bill on a friend page adds a row, and tapping it reopens the sheet filled in', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [ledgerProvider.overrideWith(() => _FakeLedger(Ledger(friends: [Friend(id: 'amy', name: 'Amy')])))],
      child: const MaterialApp(home: FriendDetailPage(id: 'amy')),
    ));
    expect(find.text('Add bill'), findsOneWidget);

    await tester.tap(find.text('Add bill'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('bill-title')), 'Parking');
    await tester.enterText(find.byKey(const ValueKey('bill-amount')), '5');
    await tester.tap(find.widgetWithText(FilledButton, 'Add bill'));
    await tester.pumpAndSettle();

    expect(find.text('Parking · ${shortDate(todayKL())}'), findsOneWidget);
    expect(find.text('RM 5.00'), findsWidgets);

    await tester.tap(find.text('Parking · ${shortDate(todayKL())}'));
    await tester.pumpAndSettle();
    expect(find.text('Edit bill'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Parking'), findsOneWidget);
    expect(find.widgetWithText(TextField, '5.00'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('bill-amount')), '8.50');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('RM 8.50'), findsWidgets);
  });
}
