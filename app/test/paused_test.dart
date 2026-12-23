import 'package:cukup/core/cap_rule.dart';
import 'package:cukup/data/db.dart';
import 'package:cukup/data/providers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<bool> giftsCountAfter(void Function(ProviderContainer c) start) async {
    setCapOff(const ['bills']);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final c = ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
    start(c);
    await db.replaceCategories([CategoriesCompanion.insert(id: const Value(3), name: 'Gifts', kind: 'spend', capDefault: const Value(false))]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final counts = capDefault('Gifts');
    c.dispose();
    await db.close();
    return counts;
  }

  test('the cap rule follows your categories while something holds on to it', () async {
    expect(await giftsCountAfter((c) => c.listen(capRuleProvider, (_, _) {})), isFalse);
  });

  // Why app.dart watches the background jobs instead of reading them once: a provider nobody watches is paused.
  test('a job that is only read once stops noticing changes', () async {
    expect(await giftsCountAfter((c) => c.read(capRuleProvider)), isTrue);
  });
}
