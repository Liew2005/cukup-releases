import '../data/db.dart';

// What the phone sends for an entry. The server refuses anything outside its limits, so the limits are applied here,
// in one place: an entry can be trimmed on its way out, but it is never turned away for being too long.

const maxCents = 100000000; // RM 1,000,000
const _maxItems = 100;

/// At most [max] characters, never cutting an emoji in half.
String clip(String s, int max) {
  final t = s.trim();
  if (t.length <= max) return t;
  var end = max;
  if ((t.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
  return t.substring(0, end).trim();
}

String? clipOrNull(String? s, int max) {
  final t = clip(s ?? '', max);
  return t.isEmpty ? null : t;
}

/// Rows the server can store: no minus lines (the receipt total already includes a discount) and at most 100.
/// Anything past that is added up into one row for yours and one for the rest.
List<Map<String, Object?>> _items(List<TxnItem> items) {
  final rows = [for (final i in items) if (i.priceCents >= 0) i];
  Map<String, Object?> row(String id, String name, int cents, bool included) => {'id': id, 'name': clip(name, 120).isEmpty ? 'Item' : clip(name, 120), 'price_cents': cents, 'included': included};
  if (rows.length <= _maxItems) return [for (final i in rows) row(i.id, i.name, i.priceCents, i.included)];
  final rest = rows.sublist(_maxItems - 2);
  int sum(bool mine) => rest.where((i) => i.included == mine).fold<int>(0, (s, i) => s + i.priceCents);
  return [
    for (final i in rows.take(_maxItems - 2)) row(i.id, i.name, i.priceCents, i.included),
    if (rest.any((i) => i.included)) row(rest.firstWhere((i) => i.included).id, 'More items (mine)', sum(true), true),
    if (rest.any((i) => !i.included)) row(rest.firstWhere((i) => !i.included).id, 'More items (others)', sum(false), false),
  ];
}

Map<String, dynamic> txnBody(Txn t, List<TxnItem> items) {
  final total = t.receiptTotalCents;
  return {
    'spent_at': t.spentAt,
    'merchant': clip(t.merchant, 120).isEmpty ? 'Unknown' : clip(t.merchant, 120),
    'amount_cents': t.amountCents,
    'receipt_total_cents': total == null ? null : (total < t.amountCents ? t.amountCents : total), // a share cannot be more than its receipt
    'tax_cents': t.taxCents < 0 ? 0 : t.taxCents,
    'direction': t.direction,
    'category_id': t.categoryId,
    'payment_type': t.paymentType,
    'payment_method': clipOrNull(t.paymentMethod, 40),
    'counts_toward_cap': t.countsTowardCap ? 1 : 0,
    'note': clipOrNull(t.note, 500),
    'source': t.source,
    'reference': clipOrNull(t.reference, 64),
    'confidence': t.confidence?.clamp(0, 1),
    'created_at': t.createdAt,
    'updated_at': t.updatedAt,
    'deleted_at': t.deletedAt,
    'lat': t.lat,
    'lng': t.lng,
    'place': clipOrNull(t.place, 200),
    'items': _items(items),
  };
}
