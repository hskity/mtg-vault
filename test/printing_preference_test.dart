import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';

CardPrint card(
  String id, {
  String oracle = 'same-card',
  List<String> effects = const [],
  String? price,
  List<String> finishes = const ['nonfoil', 'foil'],
}) => CardPrint({
  'id': id,
  'oracle_id': oracle,
  'name': oracle,
  'set': 'test',
  'collector_number': id,
  'games': ['paper'],
  'finishes': finishes,
  'promo_types': effects,
  'prices': {'usd': price},
});
Recognition result(
  CardPrint a,
  CardPrint b, {
  double first = .55,
  double second = .55,
}) =>
    Recognition([PrintCandidate(a, first, ''), PrintCandidate(b, second, '')]);

void main() {
  test(
    'same evidence leaves ordinary and confetti unresolved in either order',
    () {
      final ordinary = card('10');
      final confetti = card(
        '20',
        effects: ['confettifoil'],
        price: '100',
        finishes: ['foil'],
      );
      expect(result(confetti, ordinary).suggestedPrint, isNull);
      expect(result(ordinary, confetti).suggestedPrint, isNull);
    },
  );
  test('prices and missing prices do not resolve equal printing evidence', () {
    expect(
      result(
        card('expensive', price: '9'),
        card('cheap', price: '1'),
      ).suggestedPrint,
      isNull,
    );
    expect(
      result(card('missing'), card('priced', price: '1')).suggestedPrint,
      isNull,
    );
    expect(
      result(
        card('expensive', price: '1'),
        card('cheap', price: '9'),
      ).suggestedPrint,
      isNull,
    );
  });
  test('collector evidence beats cheaper or ordinary printing', () {
    final exact = card(
      'exact',
      effects: ['confettifoil'],
      price: '100',
      finishes: ['foil'],
    );
    expect(
      result(
        exact,
        card('cheap', price: '1'),
        first: .84,
        second: .72,
      ).suggestedPrint?.id,
      'exact',
    );
  });
  test('stronger evidence is not overridden by rare-treatment preference', () {
    expect(
      result(
        card('confetti', effects: ['confettifoil']),
        card('regular'),
        first: .60,
        second: .55,
      ).suggestedPrint?.id,
      'confetti',
    );
  });
  test('uncertain card identity still requires correction', () {
    expect(
      result(
        card('1', oracle: 'Island'),
        card('2', oracle: 'Plains'),
      ).suggestedPrint,
      isNull,
    );
  });
  test('no candidates stays unresolved', () {
    expect(const Recognition([]).suggestedPrint, isNull);
  });
}
