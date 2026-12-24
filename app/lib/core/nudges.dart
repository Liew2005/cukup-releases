import 'time.dart';

/// The evenings to ask "Anything to log today?": the coming seven days, without today when it is over or something was
/// logged, and without Sundays when the weekly summary already comes then.
List<String> nudgeDays({required String today, required bool skipToday, required bool sundayTaken}) => [
      for (var i = skipToday ? 1 : 0; i < 7; i++)
        if (!(sundayTaken && parseYmd(addDays(today, i)).weekday == DateTime.sunday)) addDays(today, i),
    ];
