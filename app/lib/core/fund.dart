import 'dart:convert';

import 'time.dart';

/// Money put into or taken out of the savings goal by hand, next to the weekly sweeps. Each is one value under
/// `fund.` plus an id. Values are only ever changed, never removed (see core/app_state.dart), so a deleted one stays as a mark.
const fundPrefix = 'fund.';
const sweepPrefix = 'sweep.';

/// One line in the history. [cents] is negative for money taken out.
class FundLine {
  const FundLine({required this.key, required this.cents, required this.date, this.note = ''});
  final String key;
  final int cents;
  final String date; // YYYY-MM-DD; for a sweep the last day of its week
  final String note;
  bool get isSweep => key.startsWith(sweepPrefix);

  /// The value to store under [key].
  String encode() => isSweep ? '$cents' : jsonEncode({'c': cents, 'd': date, if (note.isNotEmpty) 'n': note});
}

/// What is stored in place of a deleted line. A sweep keeps a zero, so that week is not offered again.
String deletedFundValue(String key) => key.startsWith(sweepPrefix) ? '0' : '{"x":1}';

FundLine? _read(String key, String value) {
  if (key.startsWith(sweepPrefix)) {
    final cents = int.tryParse(value) ?? 0;
    final monday = key.substring(sweepPrefix.length);
    if (cents <= 0 || DateTime.tryParse(monday) == null) return null;
    return FundLine(key: key, cents: cents, date: addDays(monday, 6));
  }
  try {
    final m = jsonDecode(value) as Map;
    final cents = m['c'], date = m['d'];
    if (m['x'] != null || cents is! int || cents == 0 || date is! String || DateTime.tryParse(date) == null) return null;
    return FundLine(key: key, cents: cents, date: date, note: m['n'] is String ? m['n'] as String : '');
  } catch (_) {
    return null;
  }
}

/// Every add, take-out and sweep, newest first. [kv] holds the stored values of both kinds.
List<FundLine> fundLines(Map<String, String> kv) =>
    [for (final e in kv.entries) ?_read(e.key, e.value)]..sort((a, b) => a.date == b.date ? b.key.compareTo(a.key) : b.date.compareTo(a.date));

int fundTotal(Iterable<FundLine> lines) => lines.fold(0, (s, l) => s + l.cents);

/// What was put aside in [month] (YYYY-MM) by hand, less what was taken out. Sweeps are counted by the month review itself.
int fundMovedIn(Iterable<FundLine> lines, String month) => lines.where((l) => !l.isSweep && l.date.startsWith(month)).fold(0, (s, l) => s + l.cents);
