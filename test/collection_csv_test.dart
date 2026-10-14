import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_csv.dart';
import 'package:mtg_vault/domain/collection_card.dart';

CollectionCard sample({
  CardFinish finish = CardFinish.foil,
  String set = 'bro',
  String name = 'Mishra, Tamer of Mak Fawa',
  String language = 'pt',
  bool metadata = true,
}) => CollectionCard(
  scryfallId: 'print-1',
  name: 'Mishra, Domador de Mak Fawa',
  setName: 'The Brothers\' War',
  setCode: set,
  collectorNumber: '295',
  language: language,
  finish: finish,
  quantity: 4,
  dateAdded: DateTime.utc(2026),
  cardJson: metadata
      ? jsonEncode({
          'name': name,
          'border_color': 'borderless',
          'rarity': 'rare',
          'colors': ['B', 'R'],
          'type_line': 'Legendary Creature',
        })
      : null,
);
void main() {
  test(
    'LigaMagic matches provided header, English name, quantity, printing and foil',
    () {
      final bytes = CollectionCsv.encode([sample()], CsvFormat.ligaMagic);
      expect(bytes.take(3), [239, 187, 191]);
      final csv = utf8.decode(bytes);
      expect(
        csv.split('\r\n').first,
        CollectionCsv.ligaHeader.map(CollectionCsv.field).join(','),
      );
      expect(csv, contains('blbro'));
      expect(csv, contains('"Mishra, Tamer of Mak Fawa"'));
      expect(csv, contains(',4,,BR,R,M,Foil,295,'));
      expect(csv, isNot(contains('Mishra, Domador')));
    },
  );
  test(
    'English CSV quotes comma, quote, newline and preserves unknowns and etched',
    () {
      final csv = utf8.decode(
        CollectionCsv.encode([
          sample(name: 'A, "B"\nC', language: 'und', finish: CardFinish.etched),
        ], CsvFormat.moxfield),
      );
      expect(
        csv,
        contains('Count,Tradelist Count,Name,Edition,Condition,Language,Foil'),
      );
      expect(csv, contains('"A, ""B""\nC"'));
      expect(csv, contains(',bro,,,etched,'));
      expect(csv, contains(',295,'));
      final nonfoil = utf8.decode(
        CollectionCsv.encode([
          sample(finish: CardFinish.nonfoil),
        ], CsvFormat.standard),
      );
      expect(nonfoil, contains(',295,false,nonfoil,pt,'));
    },
  );
  test(
    'Legacy translated names require canonical lookup and aliases are editable',
    () {
      expect(
        () =>
            CollectionCsv.encode([sample(metadata: false)], CsvFormat.standard),
        throwsStateError,
      );
      final csv = utf8.decode(
        CollectionCsv.encode(
          [sample(metadata: false)],
          CsvFormat.ligaMagic,
          englishNames: {'print-1': 'Mishra, Tamer of Mak Fawa'},
          ligaCodes: {'bro:': 'custom'},
        ),
      );
      expect(csv, contains(',custom,'));
      expect(csv, contains('Tamer'));
      expect(CollectionCsv.ligaCode(sample(set: 'apc')), 'ap');
    },
  );
}
