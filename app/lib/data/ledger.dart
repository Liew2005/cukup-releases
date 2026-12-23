import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/config.dart';
import '../core/ledger.dart';
import '../core/time.dart';
import 'api.dart';
import 'db.dart';
import 'providers.dart';

const _docKey = 'ledger.doc';
const _stampKey = 'ledger.updated';
const _dirtyKey = 'ledger.dirty';
const _payLinkKey = 'ledger.paylink';

Future<Ledger> loadLedger(AppDatabase db) async => Ledger.decode(await db.getKv(_docKey), updatedAt: await db.getKv(_stampKey) ?? '');

Future<void> _saveLocal(AppDatabase db, Ledger l, {required bool dirty}) => db.transaction(() async {
      await db.setKv(_docKey, l.encode());
      await db.setKv(_stampKey, l.updatedAt);
      await db.setKv(_dirtyKey, dirty ? '1' : '0');
    });

/// Runs [then] only if the ledger on this phone is still the copy stamped [stamp], so a change made while the
/// server was being asked is never marked as sent or written over.
Future<bool> _ifUnchanged(AppDatabase db, String stamp, Future<void> Function() then) => db.transaction(() async {
      if ((await db.getKv(_stampKey) ?? '') != stamp) return false;
      await then();
      return true;
    });

/// When the ledger on this phone was last changed; null when there is none.
Future<String?> ledgerStamp(AppDatabase db) async {
  final s = await db.getKv(_stampKey);
  return s == null || s.isEmpty ? null : s;
}

/// Two-way sync of the friends ledger. The phone is the only writer, so the newest copy wins:
/// push when this phone changed it, pull when the server has a newer one. Returns true if the local copy changed.
/// [remote]: the server's copy when it came with the rest of the sync. "same" means it is the copy already here.
Future<bool> syncLedger(AppDatabase db, ApiClient api, {Map<String, dynamic>? remote}) async {
  final local = await loadLedger(db);
  final dirty = await db.getKv(_dirtyKey) == '1';
  if (remote?['same'] == true && !dirty) return false;
  remote ??= await api.ledger();
  final remoteDoc = remote['doc'] as String?;
  final remoteAt = remote['updated_at'] as String?;

  if (dirty || (remoteDoc == null && local.updatedAt.isNotEmpty)) {
    if (local.updatedAt.isEmpty) return false;
    final res = await api.putLedger(local.encode(), local.updatedAt);
    if (res['stored'] == true) {
      await _ifUnchanged(db, local.updatedAt, () => db.setKv(_dirtyKey, '0')); // changed meanwhile: still to be sent
      return false;
    }
    final newerDoc = res['doc'] as String?;
    if (newerDoc == null) return false;
    return _ifUnchanged(db, local.updatedAt, () => _saveLocal(db, Ledger.decode(newerDoc, updatedAt: res['updated_at'] as String? ?? ''), dirty: false));
  }
  if (remoteDoc != null && remoteAt != null && remoteAt.compareTo(local.updatedAt) > 0) {
    return _ifUnchanged(db, local.updatedAt, () => _saveLocal(db, Ledger.decode(remoteDoc, updatedAt: remoteAt), dirty: false));
  }
  return false;
}

/// Pay link added to reminder messages. Set in Settings; starts as the link given when the app was built.
Future<String> loadPayLink(AppDatabase db) async => await db.getKv(_payLinkKey) ?? defaultPayLink;
Future<void> savePayLink(AppDatabase db, String link) => db.setKv(_payLinkKey, link.trim());

/// What a deleted receipt took out of the ledger, so Undo can put it back.
class LedgerSnapshot {
  LedgerSnapshot(this.txnId, this.debts, this.split);
  final String txnId;
  final List<Debt> debts;
  final Map<String, dynamic>? split;
}

class LedgerController extends Notifier<Ledger> {
  static const _uuid = Uuid();

  @override
  Ledger build() {
    // A sync may have brought a newer copy from the server.
    ref.listen(syncProvider, (prev, next) {
      if (prev?.lastSyncAt != next.lastSyncAt) reload();
    });
    _loading = reload();
    return Ledger();
  }

  Future<void>? _loading; // the first read: a change made before it finishes would replace the ledger with an empty one
  Future<void> _ready() async => await _loading;

  Future<void> reload() async {
    final l = await loadLedger(ref.read(dbProvider));
    if (l.updatedAt.compareTo(state.updatedAt) >= 0) state = l; // never step back to a copy older than the one on screen
  }

  Future<void> _commit(Ledger l) async {
    var stamp = nowIso();
    if (stamp.compareTo(state.updatedAt) <= 0) stamp = _after(state.updatedAt); // two changes in the same millisecond still count as two
    l.updatedAt = stamp;
    state = l;
    await _saveLocal(ref.read(dbProvider), l, dirty: true);
    ref.read(syncProvider.notifier).run();
  }

  static String _after(String iso) => DateTime.fromMillisecondsSinceEpoch(DateTime.parse(iso).millisecondsSinceEpoch + 1, isUtc: true).toIso8601String();

  Ledger _copy() => Ledger(friends: [...state.friends], debts: [...state.debts], payments: [...state.payments], splits: {...state.splits});

  /// A shared receipt was saved or edited: replace what friends owe for it, and remember how it was split.
  /// Pass no [debts] and a null [split] to clear it (everyone dropped off the bill).
  Future<void> saveSplit(String txnId, Map<String, dynamic>? split, List<Debt> debts) async {
    await _ready();
    final had = state.debts.any((d) => d.txnId == txnId) || state.splits.containsKey(txnId);
    if (!had && debts.isEmpty && split == null) return; // a receipt that was never shared: nothing to do
    final l = _copy()..debts.removeWhere((d) => d.txnId == txnId);
    l.debts.addAll(debts);
    if (split == null) {
      l.splits.remove(txnId);
    } else {
      l.splits[txnId] = split;
    }
    await _commit(l);
  }

  /// The receipt was deleted: what friends owe for it goes too. Returns what was removed so Undo can bring it back.
  Future<LedgerSnapshot?> removeForTxn(String txnId) async {
    await _ready();
    final gone = state.debts.where((d) => d.txnId == txnId).toList();
    final split = state.splits[txnId];
    if (gone.isEmpty && split == null) return null;
    final l = _copy()
      ..debts.removeWhere((d) => d.txnId == txnId)
      ..splits.remove(txnId);
    await _commit(l);
    return LedgerSnapshot(txnId, gone, split);
  }

  Future<void> restoreSnapshot(LedgerSnapshot s) async {
    await _ready();
    final l = _copy()..debts.addAll(s.debts);
    if (s.split != null) l.splits[s.txnId] = s.split!;
    await _commit(l);
  }

  Future<Friend> addFriend(String name, {String? phone}) async {
    await _ready();
    final f = Friend(id: _uuid.v4(), name: name.trim(), phone: phone?.trim());
    await _commit(_copy()..friends.add(f));
    return f;
  }

  Future<void> updateFriend(String id, {required String name, String? phone}) async {
    await _ready();
    final l = _copy();
    final i = l.friends.indexWhere((f) => f.id == id);
    if (i < 0) return;
    l.friends[i] = Friend(id: id, name: name.trim(), phone: phone?.trim());
    await _commit(l);
  }

  /// Removes the friend and everything they owe or paid. In old splits their share stays as "not yours, not owed".
  Future<void> deleteFriend(String id) async {
    await _ready();
    final l = _copy();
    l.friends.removeWhere((f) => f.id == id);
    l.debts.removeWhere((d) => d.friendId == id);
    l.payments.removeWhere((p) => p.friendId == id);
    l.splits.updateAll((_, split) => markGone(split, (x) => x != id));
    await _commit(l);
  }

  Future<void> addDebts(List<Debt> debts) async {
    if (debts.isEmpty) return;
    await _ready();
    await _commit(_copy()..debts.addAll(debts));
  }

  Future<void> deleteDebt(String id) async {
    await _ready();
    await _commit(_copy()..debts.removeWhere((d) => d.id == id));
  }

  /// A bill added by hand on a friend's page was changed.
  Future<void> updateDebt(Debt d) async {
    await _ready();
    final l = _copy();
    if (l.replaceDebt(d)) await _commit(l);
  }

  Future<void> addPayment(String friendId, int cents, {String? date, String? note}) async {
    if (cents <= 0) return;
    await _ready();
    await _commit(_copy()..payments.add(Payment(id: _uuid.v4(), friendId: friendId, date: date ?? todayKL(), cents: cents, note: note)));
  }

  Future<void> restorePayment(Payment p) async {
    await _ready();
    if (state.payments.every((x) => x.id != p.id)) await _commit(_copy()..payments.add(p));
  }

  Future<void> deletePayment(String id) async {
    await _ready();
    await _commit(_copy()..payments.removeWhere((p) => p.id == id));
  }
}

final ledgerProvider = NotifierProvider<LedgerController, Ledger>(LedgerController.new);
