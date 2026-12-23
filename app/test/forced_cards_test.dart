import 'package:cukup/data/forced_cards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one payment opens its card; when it is done there is nothing left', () {
    final c = ForcedCards();
    expect(c.arrived(['a']), '/confirm/a?forced=1');
    expect(c.next('a'), isNull);
    expect(c.isOpen, isFalse);
  });

  test('a payment that arrives while a card is open waits its turn instead of covering it', () {
    final c = ForcedCards();
    c.arrived(['a']);
    expect(c.arrived(['b']), isNull);
    expect(c.arrived(['a']), isNull, reason: 'the same payment again never opens a second card');
    expect(c.next('a'), '/confirm/b?forced=1');
    expect(c.next('b'), isNull);
  });

  test('two waiting come one after the other, three or more as one list', () {
    expect((ForcedCards()..arrived([])).isOpen, isFalse);
    expect(ForcedCards().arrived(['a', 'b']), '/confirm/a?forced=1');
    final c = ForcedCards();
    expect(c.arrived(['a', 'b', 'c']), ForcedCards.listPath);
    expect(c.arrived(['d']), isNull);
    expect(c.waiting, ['a', 'b', 'c', 'd']);
    c.listDone();
    expect(c.arrived(['e']), '/confirm/e?forced=1');
  });

  test('a card that was covered lets go, and comes back when Android asks again', () {
    final c = ForcedCards();
    c.arrived(['a']);
    c.closed('a');
    expect(c.isOpen, isFalse);
    expect(c.arrived(['a']), '/confirm/a?forced=1');
    c.closed('someone-else');
    expect(c.isOpen, isTrue);
  });
}
