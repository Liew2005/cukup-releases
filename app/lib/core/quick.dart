/// Keypad input for the amount. Returns the new text after pressing [key]: a digit, '.', or 'back'.
/// At most 2 decimals and 7 whole digits; no leading zeros.
String applyKey(String text, String key) {
  if (key == 'back') return text.isEmpty ? text : text.substring(0, text.length - 1);
  if (key == '.') {
    if (text.contains('.')) return text;
    return text.isEmpty ? '0.' : '$text.';
  }
  final dot = text.indexOf('.');
  if (dot >= 0) return text.length - dot - 1 >= 2 ? text : '$text$key';
  if (text.length >= 7) return text;
  if (text == '0') return key == '0' ? text : key;
  return '$text$key';
}
