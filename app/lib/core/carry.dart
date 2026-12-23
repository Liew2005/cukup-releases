/// How much of the weekly cap is available this week after overspending is carried forward.
class CapInfo {
  const CapInfo({required this.base, required this.effective});
  final int base;
  final int effective;
  int get carried => base - effective;
}

/// Carry overspending into later weeks.
/// [pastSpent] is counted spending for each earlier week, oldest first, ending with last week.
/// Overspending (spent above that week's available cap) becomes debt. Each week takes at most
/// [maxShare] of the base cap off to pay the debt back; whatever is left rolls on to the next week.
/// Underspending never adds to a later week (leftover money goes to the savings sweep instead).
/// [pastCaps]: the cap each of those weeks had, when it was different from today's.
CapInfo carryOver({required int base, required List<int> pastSpent, List<int>? pastCaps, double maxShare = 0.5}) {
  if (base <= 0) return CapInfo(base: base, effective: base);
  var debt = 0;
  for (var i = 0; i < pastSpent.length; i++) {
    final was = pastCaps == null ? base : pastCaps[i];
    final most = (was * maxShare).floor();
    final cut = debt < most ? debt : most;
    final available = was - cut;
    final over = pastSpent[i] > available ? pastSpent[i] - available : 0;
    debt = debt - cut + over;
  }
  final maxCut = (base * maxShare).floor();
  final cut = debt < maxCut ? debt : maxCut;
  return CapInfo(base: base, effective: base - cut);
}
