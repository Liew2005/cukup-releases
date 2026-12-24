import 'dart:convert';

import '../core/accounts.dart';
import '../core/push_body.dart' show clip;
import 'api.dart';
import 'db.dart';

const _key = 'detected.newcards'; // cards that still have to become accounts: name -> credit_card | debit

Future<Map<String, String>> _waiting(AppDatabase db) async {
  try {
    return {for (final e in (jsonDecode(await db.getKv(_key) ?? '{}') as Map).entries) '${e.key}': '${e.value}'};
  } catch (_) {
    return {};
  }
}

/// A card Google Wallet paid with for the first time: it becomes an account on the next sync, however long that takes.
/// Until then its payment has no account to belong to.
Future<void> rememberCard(AppDatabase db, String card, String type) async => db.setKv(_key, jsonEncode({...await _waiting(db), card: type}));

/// Adds the cards that are waiting. Returns true when the list of accounts changed. Never stops a sync.
Future<bool> addWaitingCards(AppDatabase db, ApiClient api) async {
  final waiting = await _waiting(db);
  if (waiting.isEmpty) return false;
  final accounts = await db.getPaymentMethods();
  final left = {...waiting};
  var added = false;
  for (final e in waiting.entries) {
    if (accountOfCard(accounts, e.key) == null) {
      try {
        await api.addPaymentMethod({'name': clip(e.key, 40), 'type': e.value, 'wallet_name': clip(e.key, 80), 'last4': endDigits(e.key)});
        added = true;
      } on ApiException catch (x) {
        if (x.isTemporary || x.status == 401) break; // offline or not signed in: next time
      }
    }
    left.remove(e.key);
  }
  await db.setKv(_key, jsonEncode(left));
  return added;
}
