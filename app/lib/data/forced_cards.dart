import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which payments still have to be asked about full screen ("Ask right after I pay"), and what is on the screen now.
/// One card at a time: a payment that arrives while a card is open waits its turn. Three or more waiting are shown as
/// one list instead of card after card. No Flutter widgets here, so the rules can be tested on their own.
class ForcedCards {
  static const listPath = '/waiting';
  static const listFrom = 3;

  final List<String> _queue = [];
  String? _open; // the id on the card, or listPath while the list is open

  List<String> get waiting => List.unmodifiable(_queue);
  bool get isOpen => _open != null;

  /// Payments to ask about. Returns the screen to open now, or null when one is already up (they wait behind it).
  String? arrived(Iterable<String> ids) {
    for (final id in ids) {
      if (id.isNotEmpty && !_queue.contains(id)) _queue.add(id);
    }
    return _open == null ? _pick() : null;
  }

  /// The card for [id] is finished with (saved, deleted, Later or split). Returns the next screen, or null when done.
  String? next(String id) {
    _queue.remove(id);
    _open = null;
    return _pick();
  }

  /// The list is finished with: everything on it was answered, or put off together.
  void listDone() {
    _queue.clear();
    _open = null;
  }

  /// The card went away without an answer (another app covered it, or the app moved on). Android asks again.
  void closed(String id) {
    if (_open != id) return;
    _queue.remove(id);
    _open = null;
  }

  String? _pick() {
    if (_queue.isEmpty) return null;
    if (_queue.length >= listFrom) return _open = listPath;
    _open = _queue.first;
    return '/confirm/$_open?forced=1';
  }
}

final forcedCardsProvider = Provider<ForcedCards>((ref) => ForcedCards());
