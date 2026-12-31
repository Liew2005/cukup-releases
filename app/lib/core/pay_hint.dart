import '../data/db.dart';

// Words for each way to pay, as order pages print them. SPayLater comes before ShopeePay: its long name contains it.
final _later = RegExp(r'\bs\s?pay\s?later\b|\bshopee\s?pay\s?later\b|\bpay\s?later\b|先用后付', caseSensitive: false);
final _shopeeLater = RegExp(r's\s?pay\s?later|shopee', caseSensitive: false);
final _wallets = <RegExp, RegExp>{
  RegExp(r'shopee\s?pay', caseSensitive: false): RegExp(r'shopee', caseSensitive: false),
  RegExp(r"touch\s?['’`]?\s?n\s?['’`]?\s?go|\btng\b", caseSensitive: false): RegExp(r"touch|\btng\b", caseSensitive: false),
  RegExp(r'grab\s?pay', caseSensitive: false): RegExp(r'grab', caseSensitive: false),
  RegExp(r'\bboost\b', caseSensitive: false): RegExp(r'boost', caseSensitive: false),
  RegExp(r'alipay|支付宝', caseSensitive: false): RegExp(r'alipay|支付宝', caseSensitive: false),
  RegExp(r'we\s?chat\s?pay|微信支付', caseSensitive: false): RegExp(r'we\s?chat|微信', caseSensitive: false),
};
final _cash = RegExp(r'\bcash\s+on\s+delivery\b|\bcod\b|\bcash\b|\btunai\b|货到付款', caseSensitive: false);
final _credit = RegExp(r'\bcredit\b|\bvisa\b|\bmaster\s?card\b|\bamex\b|kad\s+kredit|信用卡', caseSensitive: false);
final _debit = RegExp(r'\bdebit\b|\bfpx\b|online\s+banking|perbankan', caseSensitive: false);
final _label = RegExp(r'^(?:payment\s+method|paid\s+(?:with|by|via|using)|payment\s+(?:via|by|type)|kaedah\s+(?:pem)?bayaran|支付方式|付款方式)\s*[:：]?\s*(.*)$', caseSensitive: false);

/// The account a screenshot's wording points at, or null when it is not clear: then you are asked, never guessed for.
PayMethod? accountForHint(List<PayMethod> accounts, String? hint) {
  final h = (hint ?? '').trim();
  if (h.isEmpty) return null;
  PayMethod? only(Iterable<PayMethod> l) => l.length == 1 ? l.single : null;
  final low = h.toLowerCase();

  final same = accounts.where((a) => a.name.trim().toLowerCase() == low).firstOrNull;
  if (same != null) return same;
  if (_later.hasMatch(h)) {
    // Atome is one as well: the one the page names, else Shopee's, else the first.
    final later = accounts.where((a) => a.type == 'spaylater');
    return later.where((a) => low.contains(a.name.trim().toLowerCase())).firstOrNull ?? later.where((a) => _shopeeLater.hasMatch(a.name)).firstOrNull ?? later.firstOrNull;
  }
  for (final digits in RegExp(r'(?<!\d)\d{4}(?!\d)').allMatches(h)) {
    final card = only(accounts.where((a) => a.last4 == digits.group(0)));
    if (card != null) return card;
  }
  for (final e in _wallets.entries) {
    if (e.key.hasMatch(h)) return only(accounts.where((a) => a.type != 'spaylater' && e.value.hasMatch(a.name)));
  }
  final named = only(accounts.where((a) => a.name.trim().length > 3 && low.contains(a.name.trim().toLowerCase())));
  if (named != null) return named;
  if (_debit.hasMatch(h)) return only(accounts.where((a) => a.type == 'debit'));
  if (_credit.hasMatch(h)) return only(accounts.where((a) => a.type == 'credit_card'));
  if (_cash.hasMatch(h)) return only(accounts.where((a) => a.type == 'cash'));
  return null;
}

/// Reads how it was paid from the text of an order page without the server: what follows "Payment Method", else a name
/// that can only be a way to pay. Words like "credit" on their own say too little.
String? payHintIn(List<String> lines) {
  for (var i = 0; i < lines.length; i++) {
    final m = _label.firstMatch(lines[i].trim());
    if (m == null) continue;
    final v = m.group(1)!.trim();
    if (v.isNotEmpty) return v;
    if (i + 1 < lines.length) return lines[i + 1].trim();
  }
  for (final l in lines) {
    final m = _later.firstMatch(l) ?? _wallets.keys.map((r) => r.firstMatch(l)).nonNulls.firstOrNull;
    if (m != null) return m.group(0);
  }
  return null;
}
