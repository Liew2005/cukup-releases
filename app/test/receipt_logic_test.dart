
import 'package:cukup/data/local_parser.dart';
import 'package:flutter_test/flutter_test.dart';


void main() {

  group('LocalReceiptParser', () {
    const today = '2026-11-04';

    test('reads a typical Malaysian kopitiam receipt', () {
      final r = LocalReceiptParser.parse('''
KOPITIAM LIM KEE SDN BHD
Jln Reko, Kajang
Tel: 03-8736 1234
Date: 03/11/2026 12:41
Nasi lemak ayam 9.80
Teh ais 2.50
Mee goreng 8.00
Subtotal 20.30
SST 6% 1.22
Rounding -0.02
TOTAL RM 21.50
CASH 50.00
CHANGE 28.50
''', today: today);
      expect(r.merchant, 'KOPITIAM LIM KEE SDN BHD');
      expect(r.date, '2026-11-03');
      expect(r.items.map((i) => i.name), ['Nasi lemak ayam', 'Teh ais', 'Mee goreng']);
      expect(r.items.map((i) => i.priceCents), [980, 250, 800]);
      expect(r.taxCents, 122);
      expect(r.roundingCents, -2);
      expect(r.totalCents, 2150);
      expect(r.warnings, isEmpty);
      expect(r.via, 'offline');
    });

    test('flags items that do not add up', () {
      final r = LocalReceiptParser.parse('SHOP A\nItem one 10.00\nTOTAL 25.00', today: today);
      expect(r.warnings.any((w) => w.startsWith('total_mismatch_')), isTrue);
      expect(r.confidence, lessThan(0.5));
    });

    test('infers a missing total', () {
      final r = LocalReceiptParser.parse('SHOP A\nItem one 10.00\nItem two 5.00', today: today);
      expect(r.totalCents, 1500);
      expect(r.warnings, contains('total_inferred'));
    });

    test('prices that already include tax are accepted', () {
      final r = LocalReceiptParser.parse('SHOP A\nItem one 10.00\nItem two 5.00\nSST 6% 0.85\nTOTAL 15.00', today: today);
      expect(r.warnings, contains('prices_include_tax'));
    });

    test('handles other date styles and rejects bad ones', () {
      expect(LocalReceiptParser.parse('X SHOP\nA 1.00\n2026-10-30 10:00', today: today).date, '2026-10-30');
      expect(LocalReceiptParser.parse('X SHOP\nA 1.00\n03 Nov 2026', today: today).date, '2026-11-03');
      expect(LocalReceiptParser.parse('X SHOP\nA 1.00\n31/02/2026', today: today).date, isNull);
      expect(LocalReceiptParser.parse('X SHOP\nA 1.00\n01/01/2030', today: today).date, isNull);
    });

    test('quantity columns are trimmed off item names', () {
      final r = LocalReceiptParser.parse('SHOP A\nTeh ais 2 2.50 5.00\nTOTAL 5.00', today: today);
      expect(r.items.single.name, 'Teh ais');
      expect(r.items.single.priceCents, 500);
    });

    test('a total that mentions tax is still the total', () {
      final r = LocalReceiptParser.parse('SHOP A\nNasi lemak 10.00\nTeh ais 4.00\nSST 6% 0.84\nTotal (incl. SST) 14.84', today: today);
      expect(r.totalCents, 1484);
      expect(r.taxCents, 84);
      expect(r.warnings, isNot(contains('total_inferred')));
    });

    test('total savings and total qty are not the total', () {
      final r = LocalReceiptParser.parse('SHOP A\nMilo 12.00\nBread 5.00\nTOTAL 15.00\nTotal savings 2.00\nTotal qty 2.00', today: today);
      expect(r.totalCents, 1500);
      expect(r.items.last.priceCents, -200); // the savings explain the difference
      expect(r.warnings, isNot(contains(startsWith('total_mismatch'))));
    });

    test('money off is negative however it is printed', () {
      final a = LocalReceiptParser.parse('SHOP A\nShirt 50.00\nMember 5.00-\nTOTAL 45.00', today: today);
      expect(a.items.last.priceCents, -500);
      final b = LocalReceiptParser.parse('SHOP A\nShirt 50.00\nDiscount 10% 5.00\nTOTAL 45.00', today: today);
      expect(b.items.last.priceCents, -500);
      expect(b.warnings.where((w) => w.startsWith('total_mismatch')), isEmpty);
    });

    test('empty or junk text does not throw', () {
      expect(() => LocalReceiptParser.parse('', today: today), returnsNormally);
      expect(LocalReceiptParser.parse('asdf qwer', today: today).warnings, contains('no_items'));
    });
  });
}
