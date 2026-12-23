import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/time.dart';

/// Today's date in Malaysia (YYYY-MM-DD). Watch it wherever a screen depends on the day or the week, so an app left
/// open overnight moves on at midnight, or the moment you come back to it.
class TodayController extends Notifier<String> {
  Timer? _midnight;

  @override
  String build() {
    final watcher = AppLifecycleListener(onResume: check); // timers stop while the phone sleeps
    ref.onDispose(() {
      watcher.dispose();
      _midnight?.cancel();
    });
    _arm();
    return now();
  }

  /// Overridden in tests.
  @visibleForTesting
  String now() => todayKL();

  void _arm() {
    final t = DateTime.now().toUtc().add(const Duration(hours: 8));
    _midnight?.cancel();
    _midnight = Timer(DateTime.utc(t.year, t.month, t.day + 1).difference(t) + const Duration(seconds: 1), check);
  }

  void check() {
    final t = now();
    if (t != state) state = t;
    _arm();
  }
}

final todayProvider = NotifierProvider<TodayController, String>(TodayController.new);
