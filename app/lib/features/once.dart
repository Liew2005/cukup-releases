import 'package:flutter/widgets.dart';

import '../core/format.dart';

const saveFailed = 'Could not save. Nothing was changed. Try again.';

/// The entry is in, only what friends owe for it is not. Saying "nothing was changed" here would get it logged twice.
String splitLost(int cents) => 'Saved ${rm(cents)}, but not what your friends owe for it. Open the entry in Activity and tap Edit to add them.';

/// Runs a step that comes after the entry is saved, which must not undo or hide that. False when it failed.
Future<bool> kept(Future<void> Function() step) async {
  try {
    await step();
    return true;
  } catch (e, s) {
    debugPrint('after save: $e\n$s');
    return false;
  }
}

/// The one way every form saves: a second tap while the first is running does nothing, and when something goes wrong the
/// form is handed back with a message instead of a button that stays dead.
mixin Once<W extends StatefulWidget> on State<W> {
  bool _running = false;

  Future<void> once(Future<void> Function() body, {required void Function() failed}) async {
    if (_running) return;
    _running = true;
    try {
      await body();
    } catch (e, s) {
      debugPrint('save failed: $e\n$s');
      if (mounted) setState(failed);
    } finally {
      _running = false;
    }
  }
}
