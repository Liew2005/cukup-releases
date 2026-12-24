import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:uuid/uuid.dart';

import '../core/fund.dart';
import '../core/guards.dart';
import '../core/format.dart';
import '../core/time.dart';
import 'carry.dart';
import 'db.dart';
import 'providers.dart';
import 'today.dart';

/// Week-end sweep: money you did not spend under last week's cap, moved toward a savings goal.
/// Synced with the server (core/app_state.dart): `sweep.<monday>` = cents swept, `sweepskip.<monday>`, `goal.name`, `goal.target_cents`,
/// and `fund.<id>` for money added or taken out by hand (core/fund.dart).
class SweepState {
  const SweepState({this.goalName, this.goalTargetCents = 0, this.savedCents = 0, this.offerCents, required this.lastMonday});
  final String? goalName;
  final int goalTargetCents;
  final int savedCents;
  final int? offerCents; // under-cap amount from last week waiting for a yes or no; null when there is nothing to offer
  final String lastMonday;
  bool get hasGoal => goalName != null && goalTargetCents > 0;
}

final sweepTickProvider = StateProvider<int>((ref) => 0);

final sweepProvider = FutureProvider.autoDispose<SweepState>((ref) async {
  ref.watch(sweepTickProvider);
  ref.watch(weekSpentProvider); // re-check when entries change
  final db = ref.read(dbProvider);
  final lastMonday = addDays(mondayOf(ref.watch(todayProvider)), -7);
  final name = await db.getKv('goal.name');
  final target = int.tryParse(await db.getKv('goal.target_cents') ?? '') ?? 0;
  final saved = fundTotal(await readFund(db));
  int? offer;
  final goalSet = name != null && target > 0;
  if (goalSet && await db.getKv('sweep.$lastMonday') == null && await db.getKv('sweepskip.$lastMonday') == null) {
    final cap = (await loadCapInfo(db, monday: lastMonday)).effective; // last week's available cap, carry included
    final spent = await db.weekSpentFor(lastMonday);
    if (spent > 0) offer = sweepable(capCents: cap, spentCents: spent); // a week with nothing logged proves nothing
  }
  return SweepState(goalName: name, goalTargetCents: target, savedCents: saved, offerCents: offer, lastMonday: lastMonday);
});

Future<List<FundLine>> readFund(AppDatabase db) async => fundLines({...await db.kvPrefix(sweepPrefix), ...await db.kvPrefix(fundPrefix)});

/// The history of the savings goal, newest first.
final fundProvider = FutureProvider.autoDispose<List<FundLine>>((ref) {
  ref.watch(sweepTickProvider);
  return readFund(ref.read(dbProvider));
});

/// Puts money in ([cents] above zero), takes it out (below zero), or changes the line [key]. Returns why not, or null when
/// it is done. The total can never go below zero, whatever is changed.
Future<String?> saveFundLine(WidgetRef ref, {String? key, required int cents, required String date, String note = ''}) =>
    _changeFund(ref, FundLine(key: key ?? '$fundPrefix${const Uuid().v4()}', cents: cents, date: date, note: note.trim()));

Future<String?> deleteFundLine(WidgetRef ref, FundLine line) => _changeFund(ref, FundLine(key: line.key, cents: 0, date: line.date));

Future<String?> _changeFund(WidgetRef ref, FundLine next) async {
  final db = ref.read(dbProvider);
  final tick = ref.read(sweepTickProvider.notifier);
  final sync = ref.read(syncProvider.notifier);
  final others = fundTotal((await readFund(db)).where((l) => l.key != next.key));
  if (others + next.cents < 0) {
    return next.cents < 0 ? 'There is only ${rm(others)} in it.' : 'More than that has been taken out since. Change or delete the take-out first.';
  }
  await db.setKv(next.key, next.cents == 0 ? deletedFundValue(next.key) : next.encode());
  tick.state++;
  sync.run();
  return null;
}

Future<void> doSweep(WidgetRef ref, SweepState s) async {
  final offer = s.offerCents;
  if (offer == null) return;
  await ref.read(dbProvider).setKv('sweep.${s.lastMonday}', '$offer');
  ref.read(sweepTickProvider.notifier).state++;
}

Future<void> skipSweep(WidgetRef ref, SweepState s) async {
  await ref.read(dbProvider).setKv('sweepskip.${s.lastMonday}', '1');
  ref.read(sweepTickProvider.notifier).state++;
}

Future<void> saveGoal(WidgetRef ref, String name, int targetCents) async {
  final db = ref.read(dbProvider);
  await db.setKv('goal.name', name);
  await db.setKv('goal.target_cents', '$targetCents');
  ref.read(sweepTickProvider.notifier).state++;
}
