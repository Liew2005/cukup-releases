import '../data/db.dart';
import 'guards.dart';
import 'time.dart';

/// What Settings > Check my data compares. Only the rules live here, so they can be tested; data/data_checker.dart gathers
/// the lists and features/check_page.dart shows the answer.

/// Two entries that may be one payment: [noticed] came from a notification, [own] you logged yourself.
class DoublePair {
  const DoublePair(this.noticed, this.own);
  final Txn noticed;
  final Txn own;
  String get key => '${noticed.id}|${own.id}';
}

class DataCheck {
  const DataCheck({required this.entries, required this.notOnServer, required this.notHere, required this.photosNotOnServer, required this.scansWithoutPhoto, required this.doubles});
  final int entries; // live ones on this phone
  final List<Txn> notOnServer; // missing there, or an older copy, and not already waiting to be sent
  final int notHere; // on the server, but missing or older on this phone
  final List<String>? photosNotOnServer; // null when the server could not say
  final List<Txn>? scansWithoutPhoto;
  final List<DoublePair> doubles;

  bool get needsFix => notOnServer.isNotEmpty || notHere > 0 || (photosNotOnServer?.isNotEmpty ?? false);
}

/// [server] is every row the server has, as it sent them. [waiting] holds the ids of changes still to be sent (photos as
/// "img:" and the entry's id). [settled] holds the pairs you said are two payments.
DataCheck compareData({required List<Txn> local, required List<Map<String, dynamic>> server, required Set<String> photosHere, required Set<String>? photosThere, required Set<String> waiting, Set<String> settled = const {}}) {
  final mine = {for (final t in local) t.id: t};
  final there = {for (final r in server) r['id'] as String: r};
  final live = [for (final t in local) if (t.deletedAt == null) t];

  final notOnServer = [
    for (final t in local)
      if (!waiting.contains(t.id) && (there[t.id] == null ? t.deletedAt == null : t.updatedAt.compareTo(there[t.id]!['updated_at'] as String) > 0)) t,
  ];
  var notHere = 0;
  for (final r in server) {
    final t = mine[r['id']];
    if (waiting.contains(r['id'])) continue;
    if (t == null ? r['deleted_at'] == null : (r['updated_at'] as String).compareTo(t.updatedAt) > 0) notHere++;
  }
  return DataCheck(
    entries: live.length,
    notOnServer: notOnServer,
    notHere: notHere,
    photosNotOnServer: photosThere == null ? null : [for (final t in live) if (photosHere.contains(t.id) && !photosThere.contains(t.id) && !waiting.contains('${AppDatabase.photoOpPrefix}${t.id}')) t.id],
    scansWithoutPhoto: photosThere == null ? null : [for (final t in live) if (t.source == 'scan' && !photosHere.contains(t.id) && !photosThere.contains(t.id)) t],
    doubles: findDoubles(live, settled),
  );
}

/// A noticed payment and one logged by hand or scan, of the same amount and logged within two hours of each other.
List<DoublePair> findDoubles(List<Txn> live, [Set<String> settled = const {}]) {
  final own = [for (final t in live) if (t.deletedAt == null && t.direction == 'spend' && t.source != 'recurring' && !isDetectedEntry(t)) t];
  final out = <DoublePair>[];
  for (final d in live) {
    if (d.deletedAt != null || d.direction != 'spend' || !isDetectedEntry(d)) continue;
    final at = DateTime.tryParse(d.createdAt);
    if (at == null) continue;
    final paid = d.receiptTotalCents ?? d.amountCents;
    for (final t in own) {
      if (t.amountCents != paid && t.receiptTotalCents != paid && t.amountCents != d.amountCents) continue;
      if (daysBetween(d.spentAt, t.spentAt).abs() > 1) continue;
      final made = DateTime.tryParse(t.createdAt);
      if (made == null || made.difference(at).abs() > sameWindow) continue;
      final p = DoublePair(d, t);
      if (!settled.contains(p.key)) out.add(p);
    }
  }
  return out..sort((a, b) => b.noticed.createdAt.compareTo(a.noticed.createdAt));
}
