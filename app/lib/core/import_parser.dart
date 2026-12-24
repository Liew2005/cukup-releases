import 'pay_hint.dart';

/// What could be read from a screenshot of a payment (Touch 'n Go, a bank) or of an online order.
class ImportedPayment {
  const ImportedPayment({this.amountCents, this.foreignCents, this.payHint, this.payee, this.reference, this.date});
  final int? amountCents; // in ringgit; null when the page shows only yuan
  final int? foreignCents; // yuan, when there is no ringgit on the page
  final String? payHint; // how it was paid, as printed
  final String? payee;
  final String? reference;
  final String? date; // YYYY-MM-DD
}

const _months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};

final _amountRe = RegExp(r'(?:RM|MYR)\s*-?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)', caseSensitive: false);
final _labelRe = RegExp(r'^(?:paid\s+to|pay\s+to|transfer(?:red)?\s+to|merchant(?:\s+name)?|payee|recipient(?:\s+name)?|beneficiary(?:\s+name)?|to)\s*[:\-]?\s*(.*)$', caseSensitive: false);
final _refRe = RegExp(r'(?:\bref(?:erence)?\b(?:\s*(?:no|number|id)\b)?|transaction\s*(?:no|number|id)|txn\s*(?:no|id)|trans\s*id)\.?\s*[:#]?\s*([A-Za-z0-9]{6,})', caseSensitive: false);
final _amountLabelRe = RegExp(r'amount|total|paid|payment|pay\b|debit', caseSensitive: false);

// Order pages: the line that says what was paid in the end, and lines that look like it but are not.
final _finalRe = RegExp(r'order\s+total|total\s+(?:payment|paid|amount|payable)|grand\s+total|amount\s+paid|jumlah\s+(?:bayaran|pesanan|keseluruhan)|实付款?|应付款?|合计|总计', caseSensitive: false);
final _notFinalRe = RegExp(r'sub\s*-?\s*total|shipping|delivery|voucher|discount|saved|coins?|cashback|instal|balance|limit|penghantaran|baucar|diskaun|baki|运费|优惠|小计', caseSensitive: false);
final _yuanRe = RegExp(r'(?:[¥￥]|CNY|RMB)\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)', caseSensitive: false);
final _orderRe = RegExp(r'(?:order\s*(?:id|no|number|sn)\b|no\.?\s*pesanan|订单(?:编号|号))\.?\s*[:：#]?\s*([A-Za-z0-9]{8,})?', caseSensitive: false);
const _shops = {'shopee': 'Shopee', 'lazada': 'Lazada', 'tiktok': 'TikTok Shop', 'taobao': 'Taobao', '淘宝': 'Taobao', 'foodpanda': 'foodpanda', 'grab': 'Grab'};

/// The amount matched by [re] that was paid in the end: on (or right under) a line that says so, else on any line that
/// speaks of paying, else the first one there is.
int? _paidAmount(List<String> lines, RegExp re) {
  int? on(int i) {
    if (i >= lines.length) return null;
    final m = re.allMatches(lines[i]).lastOrNull; // "Total 2 items: RM 45.90"
    final c = m == null ? null : _cents(m.group(1)!);
    return c != null && c > 0 ? c : null;
  }

  for (var i = 0; i < lines.length; i++) {
    if (!_finalRe.hasMatch(lines[i]) || _notFinalRe.hasMatch(lines[i])) continue;
    final c = on(i) ?? on(i + 1);
    if (c != null) return c;
  }
  int? rest;
  for (var i = 0; i < lines.length; i++) {
    if (_notFinalRe.hasMatch(lines[i])) continue;
    final c = on(i);
    if (c == null) continue;
    if (_amountLabelRe.hasMatch(lines[i])) return c;
    rest ??= c;
  }
  if (rest != null) return rest;
  for (var i = 0; i < lines.length; i++) {
    final c = on(i);
    if (c != null) return c;
  }
  return null;
}

int? _cents(String s) {
  final v = double.tryParse(s.replaceAll(',', ''));
  return v == null ? null : (v * 100).round();
}

/// Reads amount, payee, reference and date from OCR text of a payment screenshot. Null when no amount is found.
/// [today] (YYYY-MM-DD) rejects dates in the future.
ImportedPayment? parseImport(String text, {required String today}) {
  final lines = [for (final l in text.split('\n')) l.trim()].where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty) return null;

  final amount = _paidAmount(lines, _amountRe);
  final yuan = amount == null ? _paidAmount(lines, _yuanRe) : null;
  if (amount == null && yuan == null) return null;

  // Payee: "Paid to X" / "To X" on one row, or the label alone with the name on the next row.
  String? payee;
  for (var i = 0; i < lines.length && payee == null; i++) {
    final m = _labelRe.firstMatch(lines[i]);
    if (m == null) continue;
    var v = m.group(1)!.trim();
    if (v.isEmpty && i + 1 < lines.length) v = lines[i + 1];
    if (v.isNotEmpty && !_amountRe.hasMatch(v) && v.length <= 60) payee = v;
  }

  String? reference;
  for (var i = 0; i < lines.length && reference == null; i++) {
    final m = _refRe.firstMatch(lines[i]);
    if (m != null) {
      reference = m.group(1);
    } else if (RegExp(r'^(?:ref(?:erence)?|transaction)\s*(?:no|number|id)?\.?\s*[:#]?$', caseSensitive: false).hasMatch(lines[i]) && i + 1 < lines.length) {
      final n = RegExp(r'^[A-Za-z0-9]{6,}$').firstMatch(lines[i + 1].replaceAll(' ', ''));
      if (n != null) reference = n.group(0);
    }
  }

  for (var i = 0; i < lines.length && reference == null; i++) {
    final m = _orderRe.firstMatch(lines[i]);
    if (m == null) continue;
    reference = m.group(1) ?? (i + 1 < lines.length ? RegExp(r'^[A-Za-z0-9]{8,}$').firstMatch(lines[i + 1])?.group(0) : null);
  }
  if (payee == null) {
    final low = text.toLowerCase();
    payee = _shops.entries.where((e) => low.contains(e.key)).firstOrNull?.value;
  }

  return ImportedPayment(amountCents: amount, foreignCents: yuan, payHint: payHintIn(lines), payee: payee, reference: reference, date: _findDate(lines, today));
}

String? _findDate(List<String> lines, String today) {
  String two(int n) => n.toString().padLeft(2, '0');
  for (final l in lines) {
    final iso = RegExp(r'\b(20\d{2})-(\d{2})-(\d{2})\b').firstMatch(l);
    final named = RegExp(r'\b(\d{1,2})\s+([A-Za-z]{3})[a-z]*\.?,?\s+(20\d{2})\b').firstMatch(l);
    final slash = RegExp(r'\b(\d{1,2})[/.-](\d{1,2})[/.-](20\d{2})\b').firstMatch(l);
    String? out;
    if (iso != null) {
      out = '${iso.group(1)}-${iso.group(2)}-${iso.group(3)}';
    } else if (named != null) {
      final mo = _months[named.group(2)!.toLowerCase()];
      if (mo != null) out = '${named.group(3)}-${two(mo)}-${two(int.parse(named.group(1)!))}';
    } else if (slash != null) {
      out = '${slash.group(3)}-${two(int.parse(slash.group(2)!))}-${two(int.parse(slash.group(1)!))}'; // Malaysian day/month/year
    }
    if (out == null) continue;
    final d = DateTime.tryParse(out);
    if (d == null || out.compareTo(today) > 0) continue;
    return out;
  }
  return null;
}
