import 'package:cukup/core/quick.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('applyKey', () {
    String type(List<String> keys) => keys.fold('', applyKey);

    test('builds amounts', () => expect(type(['1', '2', '.', '5']), '12.5'));
    test('limits to two decimals', () => expect(type(['1', '.', '2', '3', '4']), '1.23'));
    test('a leading dot becomes 0.', () => expect(type(['.', '5']), '0.5'));
    test('no leading zeros', () => expect(type(['0', '0', '7']), '7'));
    test('only one dot', () => expect(type(['1', '.', '.', '2']), '1.2'));
    test('back removes the last key', () => expect(type(['1', '2', 'back']), '1'));
    test('back on empty stays empty', () => expect(type(['back']), ''));
    test('caps whole digits', () => expect(type(List.filled(10, '9')).length, 7));
  });
}
