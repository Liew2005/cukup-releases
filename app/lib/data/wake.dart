import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'carry.dart';
import 'providers.dart';
import 'receipt_photos.dart';
import 'recurring_poster.dart';
import 'today.dart';
import 'updater.dart';

const _syncEvery = Duration(minutes: 1); // the phone and the website should not show different numbers for long

/// What used to happen only when the app started fresh, done again when you come back to it or the day changes:
/// repeating entries that are due, a sync if the last one is a while ago, and an update check once a day.
final wakeProvider = Provider<void>((ref) {
  Future<void> wake() async {
    await postDueRecurring(ref.read(dbProvider)).catchError((_) => 0);
    if (!ref.mounted) return;
    await noteWeekCap(ref.read(dbProvider)).catchError((_) {});
    if (!ref.mounted) return;
    final last = ref.read(syncProvider).lastSyncAt;
    if (ref.read(authProvider) == AuthStatus.signedIn && (last == null || DateTime.now().difference(last) > _syncEvery)) ref.read(syncProvider.notifier).run();
    if (updateCheckDue()) ref.invalidate(updateProvider);
  }

  final watcher = AppLifecycleListener(onResume: wake);
  if (kIsWeb) Future.microtask(wake); // a refreshed page can open on any screen, not only Home, which syncs by itself
  ref.onDispose(watcher.dispose);
  ref.listen(todayProvider, (_, _) => wake());
  ref.listen(capCentsProvider, (_, _) => noteWeekCap(ref.read(dbProvider)).catchError((_) {}), fireImmediately: true);
  Timer(const Duration(seconds: 20), () {
    if (ref.mounted) clearOldPhotos(ref.read(dbProvider));
  });
});
