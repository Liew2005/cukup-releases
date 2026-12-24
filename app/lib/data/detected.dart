import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/accounts.dart';
import '../core/guards.dart';
import '../core/pay_notif.dart';
import '../core/push_body.dart' show clip;
import '../core/time.dart';
import 'db.dart';
import 'location.dart' show locationOn;
import 'new_cards.dart';
import 'providers.dart';

const _channel = MethodChannel('cukup/share');
const _doneKey = 'detected.done';
const _cardsKey = 'detected.cards';
const _toldKey = 'detected.told'; // payments a notification has already asked about (see DetectedController.untold)
const forcedKey = 'detected.forced'; // '1': open the Confirm screen by itself right after a payment
const shotsKey = 'detected.shots'; // '1': a screenshot of an order or payment page gets a banner that offers to log it
const eveningKey = 'detected.evening'; // '0': no 9 pm check (on unless turned off)

/// True only inside the background run started by a banner Save (data/background.dart): no screen, so no lifecycle to watch.
bool detectedHeadless = false;

Future<String> _dir() async => (await getApplicationSupportDirectory()).path;

/// The file the Android listener writes (app-private). Empty when nothing was ever detected.
Future<String> _readFile() async {
  try {
    final f = File('${await _dir()}/detected.jsonl');
    return await f.exists() ? await f.readAsString() : '';
  } catch (_) {
    return '';
  }
}

/// Is Cukup allowed to read notifications? False on anything but Android.
Future<bool> detectAccess() async {
  try {
    return await _channel.invokeMethod<bool>('detectAccess') ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> openDetectSettings() async {
  try {
    await _channel.invokeMethod('detectSettings');
  } catch (_) {}
}

Future<void> openAppInfo() async {
  try {
    await _channel.invokeMethod('appInfo');
  } catch (_) {}
}

/// The detection whose banner was just tapped, if any (asked once; Android forgets it after).
Future<String?> takeConfirmId() async {
  try {
    return await _channel.invokeMethod<String>('takeConfirm');
  } catch (_) {
    return null;
  }
}

/// May Cukup open a screen by itself ("Display over other apps")? Needed for "Ask right after I pay".
Future<bool> canOverlay() async {
  try {
    return await _channel.invokeMethod<bool>('canOverlay') ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> openOverlaySettings() async {
  try {
    await _channel.invokeMethod('overlaySettings');
  } catch (_) {}
}

/// May Cukup see your photos? "all", "some" (only ones you picked: a new screenshot is never among them) or "none".
Future<String> photoAccess() async {
  try {
    return await _channel.invokeMethod<String>('photoAccess') ?? 'none';
  } catch (_) {
    return 'none';
  }
}

Future<void> askPhotoAccess() async {
  try {
    await _channel.invokeMethod('askPhotos');
  } catch (_) {}
}

/// Later: Android asks again in about 10 minutes, unless it has been answered by then.
Future<void> askAgainLater(String id) async {
  try {
    await _channel.invokeMethod('later', id);
  } catch (_) {}
}

/// The full-screen card (or list) is really on the screen, so its banner can go.
Future<void> cardShown(String id) async {
  try {
    await _channel.invokeMethod('shown', id);
  } catch (_) {}
}

/// Whether the listener is connected, and when it last heard a notification from any app. Null when unknown.
Future<({bool connected, DateTime? heardAt})?> listenerHealth() async {
  try {
    final m = await _channel.invokeMapMethod<String, Object?>('health');
    final at = m?['at'] as int? ?? 0;
    return m == null ? null : (connected: m['on'] == true, heardAt: at == 0 ? null : DateTime.fromMillisecondsSinceEpoch(at));
  } catch (_) {
    return null;
  }
}

/// Back to the app that was open before the Confirm screen opened by itself.
Future<void> leaveToPreviousApp() async {
  try {
    await _channel.invokeMethod('leave');
  } catch (_) {}
}

Future<void> _rescheduleEvening() async {
  try {
    await _channel.invokeMethod('evening');
  } catch (_) {}
}

/// Everything the listener has seen, newest first, for the log in Settings.
Future<List<LogLine>> detectedLog() async => readInbox(await _readFile(), const {}).log;

/// How a save went: written now, already there from before, or not possible yet (categories have not loaded).
enum _Stored { now, before, notYet }

/// What you chose on the Confirm sheet. Anything left null keeps what was detected.
class ConfirmChoice {
  const ConfirmChoice({this.merchant, this.cents, this.categoryId, this.paymentType, this.paymentMethod, this.note, this.countsTowardCap});
  final String? merchant;
  final int? cents;
  final int? categoryId;
  final String? paymentType;
  final String? paymentMethod;
  final String? note;
  final bool? countsTowardCap;
}

/// Payments noticed from notifications that still need a Save or Delete. Nothing becomes an entry without a Save:
/// on the banner (picked up here the next time the app is open), on the Home card, or on the Confirm sheet.
class DetectedController extends Notifier<List<Detected>> {
  Future<bool>? _running; // the reload in progress, so a second caller waits for it instead of reading an old list
  Map<String, String> _cards = const {}; // card name (lower case) -> credit_card | debit
  final Map<String, Cat> _guess = {}; // detection id -> the category it would be saved under
  Map<String, Txn> _same = const {}; // detection id -> the entry you logged yourself that may be this payment

  @override
  List<Detected> build() {
    if (!detectedHeadless) {
      final watcher = AppLifecycleListener(onResume: () {
        _db.markTablesUpdated({_db.txns, _db.txnItems, _db.pendingOps}); // a banner Save may have written while the app was in the background
        refresh();
      });
      ref.onDispose(watcher.dispose);
      ref.listen(categoriesProvider, (_, _) => refresh()); // a new or renamed category changes the guesses
      Future.microtask(refresh);
    }
    return const [];
  }

  AppDatabase get _db => ref.read(dbProvider);

  /// Set when Save was tapped on the banner but you had logged the same amount yourself around then: it waits for an answer.
  Txn? sameAs(Detected d) => _same[d.id];

  Future<Txn?> _handLogged(Detected d) async {
    if (await _db.getTxn(d.txnId) != null) return null; // it is an entry already
    return findSameNow(await _db.watchTxns(limit: 300).first, cents: d.cents, at: DateTime.fromMillisecondsSinceEpoch(d.at), date: d.date, detected: true);
  }

  /// Payments that wait for an answer and have not been asked about in a notification yet. Each is handed out once.
  Future<List<(Detected, Txn)>> untold() async {
    Set<String> told;
    try {
      told = {for (final e in jsonDecode(await _db.getKv(_toldKey) ?? '[]') as List) '$e'};
    } catch (_) {
      told = {};
    }
    final out = [for (final d in state) if (_same[d.id] != null && !told.contains(d.id)) (d, _same[d.id]!)];
    if (out.isNotEmpty) {
      final all = [...told, for (final (d, _) in out) d.id];
      await _db.setKv(_toldKey, jsonEncode(all.length > 100 ? all.sublist(all.length - 100) : all));
    }
    return out;
  }

  /// The category a detection would be saved under, for showing before Save.
  Cat? guessFor(Detected d) => _guess[d.id];

  List<PayMethod> _methods = const [];

  Future<void> _readMethods() async {
    try {
      final m = await _db.watchPaymentMethods().first.timeout(const Duration(seconds: 5));
      _methods = m.isEmpty ? builtInMethods : m;
    } catch (_) {
      if (_methods.isEmpty) _methods = builtInMethods;
    }
  }

  /// The account a payment goes under: the one behind its card, else the one named like the app, else by kind of payment.
  /// A card seen for the first time gives its own name, and becomes an account when the payment is saved.
  String? accountFor(Detected d, String? pay) {
    final card = d.card;
    if (card != null) return accountOfCard(_methods, card)?.name ?? clip(card, 40);
    return methodFor(d) ?? (pay == null ? null : accountNameFor(_methods.isEmpty ? builtInMethods : _methods, pay));
  }

  /// Your account named like the app it came from ("TNG eWallet"), if you have one.
  String? methodFor(Detected d) {
    final app = d.app.toLowerCase();
    return _methods.where((m) => m.name.toLowerCase() == app || app.startsWith(m.name.toLowerCase()) || m.name.toLowerCase().startsWith(app)).firstOrNull?.name;
  }

  /// What the card was last saved as, or null when it is new.
  String? payFor(Detected d) => d.paymentType(_cards);

  Future<Set<String>> _done() async {
    try {
      return {for (final e in jsonDecode(await _db.getKv(_doneKey) ?? '[]') as List) '$e'};
    } catch (_) {
      return {};
    }
  }

  Future<void> _markDone(Iterable<String> ids) async {
    final all = [...await _done(), ...ids];
    await _db.setKv(_doneKey, jsonEncode(all.length > 600 ? all.sublist(all.length - 600) : all));
  }

  /// Read straight from the database: a provider nobody is watching can be paused and never answer, which left Home empty.
  Future<List<Cat>> _spendCats() async {
    try {
      return (await _db.watchCategories().first.timeout(const Duration(seconds: 5))).where((c) => c.kind == 'spend').toList();
    } catch (_) {
      return const [];
    }
  }

  /// The category you last used for this shop, else Other.
  Future<Cat?> _categoryFor(String merchant, List<Cat> cats) async {
    if (cats.isEmpty) return null;
    final learned = await _db.getRule(merchant);
    return cats.where((c) => c.id == learned).firstOrNull ?? cats.where((c) => c.name.toLowerCase() == 'other').firstOrNull ?? cats.first;
  }

  /// Reads what the listener left and saves anything whose banner Save was tapped. Returns true when an entry was written.
  /// [sync] false leaves the upload to the caller (the background run waits for it before Android stops it).
  /// A reload already running is waited for and its result returned, so the Confirm screen never reads a stale list.
  Future<bool> refresh({bool sync = true}) {
    final running = _running;
    if (running != null) return running;
    final next = reload(sync: sync);
    _running = next;
    next.whenComplete(() {
      if (identical(_running, next)) _running = null;
    });
    return next;
  }

  /// One read of the inbox (see [refresh]). Overridden in tests.
  @visibleForTesting
  Future<bool> reload({bool sync = true}) async {
    Inbox? inbox;
    try {
      try {
        _cards = {for (final e in (jsonDecode(await _db.getKv(_cardsKey) ?? '{}') as Map).entries) '${e.key}': '${e.value}'};
      } catch (_) {
        _cards = const {};
      }
      await _readMethods();
      inbox = readInbox(await _readFile(), await _done());
      var changed = false;
      final saved = <String>[];
      final same = <String, Txn>{};
      final held = <Detected>[];
      for (final d in inbox.toSave) {
        final mine = await _handLogged(d);
        if (mine != null) {
          same[d.id] = mine; // the banner cannot ask, so it waits on Home for an answer instead of being logged twice
          held.add(d);
          continue;
        }
        final r = await _store(d, const ConfirmChoice());
        if (r == _Stored.now) changed = true;
        if (r != _Stored.notYet) saved.add(d.id); // not possible yet: the tap is on record, so it is tried again next time
      }
      _same = same;
      if (saved.isNotEmpty) await _markDone(saved);
      for (final d in inbox.renamed) {
        changed = await _rename(d) || changed;
      }
      for (final d in inbox.located) {
        changed = await _locate(d) || changed;
      }
      final cats = await _spendCats();
      _guess.clear();
      final waiting = [...held, ...inbox.pending]..sort((a, b) => b.at.compareTo(a.at));
      for (final d in waiting) {
        final c = await _categoryFor(d.merchant, cats);
        if (c != null) _guess[d.id] = c;
      }
      if (changed && sync) ref.read(syncProvider.notifier).run();
      state = waiting;
      await _exportContext(cats);
      return changed;
    } catch (_) {
      if (inbox != null) state = inbox.pending; // whatever went wrong, still show what is waiting
      return false;
    }
  }

  /// Finds a payment that may only just have been made: its line can still be landing, so it looks again for up to
  /// 5 seconds. Null when it was dealt with already or never turned up (see [isAnswered]).
  Future<Detected?> find(String id) async {
    for (var tries = 0; tries < 6; tries++) {
      final d = state.where((x) => x.id == id).firstOrNull;
      if (d != null) return d;
      await refresh();
      if (!ref.mounted) return null;
      final again = state.where((x) => x.id == id).firstOrNull;
      if (again != null) return again;
      if (await isAnswered(id)) return null;
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!ref.mounted) return null;
    }
    return null;
  }

  /// Saved or deleted already: in the app (the done list) or on the banner (an act line in the inbox).
  Future<bool> isAnswered(String id) async {
    if ((await _done()).contains(id)) return true;
    final mine = '"id":"$id"';
    return const LineSplitter().convert(await _readFile()).any((l) => l.contains('"k":"act"') && l.contains(mine));
  }

  /// The Confirm screen that opened by itself was covered (another page of the payment app): bring it back once.
  Future<void> reportCovered(String id) async {
    try {
      await _channel.invokeMethod('covered', id);
    } catch (_) {}
  }

  /// Writes the entry, unless it already exists or categories have not loaded yet.
  Future<_Stored> _store(Detected d, ConfirmChoice c) async {
    if (await _db.getTxn(d.txnId) != null) return _Stored.before;
    final cats = await _spendCats();
    if (cats.isEmpty) return _Stored.notYet;
    final merchant = (c.merchant ?? '').trim().isEmpty ? d.merchant : c.merchant!.trim();
    final cat = cats.where((x) => x.id == c.categoryId).firstOrNull ?? await _categoryFor(merchant, cats);
    if (cat == null) return _Stored.notYet;
    final pay = c.paymentType ?? d.paymentType(_cards) ?? 'credit_card';
    await _readMethods(); // an account may have been renamed since the last look
    final method = c.paymentMethod ?? accountFor(d, pay);
    final note = (c.note ?? '').trim();
    final now = nowIso();
    await _db.saveTxn(
      TxnsCompanion.insert(
        id: d.txnId,
        spentAt: d.date,
        merchant: merchant,
        amountCents: c.cents ?? d.cents,
        categoryId: cat.id,
        paymentType: pay,
        paymentMethod: Value(method),
        createdAt: now,
        updatedAt: now,
        direction: const Value('spend'),
        countsTowardCap: Value(pay != 'spaylater' && (c.countsTowardCap ?? cat.capDefault)), // from the category itself: with the app closed, nothing else is loaded
        source: const Value('import'),
        note: Value(note.isEmpty ? null : note),
        lat: Value(d.lat),
        lng: Value(d.lng),
      ),
      const [],
    );
    if (c.categoryId != null) await _db.learnRule(merchant, cat.id); // you picked it: remember it for this shop
    if (d.card != null && (c.paymentType == 'credit_card' || c.paymentType == 'debit' || d.chosenPay != null)) {
      _cards = {..._cards, d.card!.toLowerCase(): pay};
      await _db.setKv(_cardsKey, jsonEncode(_cards));
    }
    if (d.card != null) await _addCardMethod(d.card!, pay);
    return _Stored.now;
  }

  /// A card seen in Google Wallet becomes one of your accounts, so its payments have a card to be on and it can be picked
  /// by hand later. When that is not possible right now (offline, or saved from the banner) the next sync does it.
  Future<void> _addCardMethod(String card, String type) async {
    if (accountOfCard(_methods, card) != null) return;
    await rememberCard(_db, card, type);
    try {
      final api = ref.read(apiProvider);
      if (await addWaitingCards(_db, api)) await refreshPaymentMethods(api, _db);
    } catch (_) {
      // still remembered
    }
  }

  /// A payment saved under the app's name ("CIMB") whose shop a second app has since supplied.
  Future<bool> _rename(Detected d) async {
    final t = await _db.getTxn(d.txnId);
    if (t == null || t.deletedAt != null || t.merchant != d.app || d.shop == null) return false;
    await _db.saveTxn(t.toCompanion(true).copyWith(merchant: Value(d.shop!), updatedAt: Value(nowIso())), await _db.getItemsCompanions(t.id));
    return true;
  }

  /// A detected payment saved before its position arrived: add it now.
  Future<bool> _locate(Detected d) async {
    final t = await _db.getTxn(d.txnId);
    if (t == null || t.deletedAt != null || t.lat != null || d.lat == null) return false;
    await _db.saveTxn(t.toCompanion(true).copyWith(lat: Value(d.lat), lng: Value(d.lng), updatedAt: Value(nowIso())), await _db.getItemsCompanions(t.id));
    return true;
  }

  /// Hands the banner what it needs to guess a category and a payment type while the app is closed.
  Future<void> _exportContext(List<Cat> cats) async {
    try {
      final rules = await _db.kvPrefix('rule.');
      final dir = await _dir();
      final f = File('$dir/detect_ctx.json.tmp');
      await f.writeAsString(jsonEncode({
        'cats': {for (final c in cats) '${c.id}': c.name},
        'rules': {for (final e in rules.entries) if (int.tryParse(e.value) != null) e.key.substring(5): int.parse(e.value)},
        'cards': _cards,
        'location': await locationOn(_db), // the listener reads where you are only when this is on
        'forced': await _db.getKv(forcedKey) == '1',
        'evening': await _db.getKv(eveningKey) != '0',
        'shots': await _db.getKv(shotsKey) == '1',
        'done': (await _done()).toList().reversed.toList(), // so Later, the 9 pm check and trimming the log skip what the app dealt with
      }), flush: true);
      await f.rename('$dir/detect_ctx.json'); // swapped in whole: a payment arriving now never reads half of it
      await _rescheduleEvening();
    } catch (_) {
      // the banner falls back to "Other" and asks about the card
    }
  }

  Future<void> _finish(Detected d) async {
    await _markDone([d.id]);
    _guess.remove(d.id);
    state = [for (final x in state) if (x.id != d.id) x];
    try {
      await _channel.invokeMethod('detectCancel', d.id);
    } catch (_) {}
    await _exportContext(await _spendCats());
  }

  /// Save from the Home card or the Confirm sheet. False when it could not be saved yet: the payment stays where it was.
  Future<bool> save(Detected d, [ConfirmChoice choice = const ConfirmChoice()]) async {
    d.via = 'app';
    final r = await _store(d, choice);
    if (r == _Stored.notYet) return false;
    await _finish(d);
    if (r == _Stored.now) ref.read(syncProvider.notifier).run();
    return true;
  }

  /// It is the payment you logged yourself as [txnId]: that entry stays as you made it, and gets the place if it had none.
  Future<void> combine(Detected d, String txnId) async {
    d.via = 'same';
    final t = await _db.getTxn(txnId);
    if (t != null && t.deletedAt == null && t.lat == null && d.lat != null) {
      await _db.saveTxn(t.toCompanion(true).copyWith(lat: Value(d.lat), lng: Value(d.lng), updatedAt: Value(nowIso())), await _db.getItemsCompanions(t.id));
    }
    await _finish(d);
    ref.read(syncProvider.notifier).run();
  }

  /// Saved somewhere else (split from Check and save): clear it from the inbox, the banner and the Home card.
  Future<void> finishElsewhere(Detected d) async {
    d.via = 'split';
    await _finish(d);
  }

  /// Turns "Ask right after I pay" or the 9 pm check on or off, and tells the listener.
  Future<void> setSwitch(String key, bool on) async {
    await _db.setKv(key, on ? '1' : '0');
    await _exportContext(await _spendCats());
  }

  /// Delete: it was not a spend, or you do not want it logged.
  Future<void> dismiss(Detected d) => _finish(d);
}

final detectedProvider = NotifierProvider<DetectedController, List<Detected>>(DetectedController.new);
