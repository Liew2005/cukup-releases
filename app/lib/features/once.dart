import 'package:flutter/widgets.dart';

const saveFailed = 'Could not save. Nothing was changed. Try again.';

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
