import 'dart:convert';
import 'dart:typed_data';

import '../domain/collection_card.dart';

enum CsvFormat { standard, ligaMagic, moxfield, archidekt }

extension CsvFormatLabel on CsvFormat {
  String get label => switch (this) {
    CsvFormat.standard => 'CSV completo',
    CsvFormat.ligaMagic => 'LigaMagic',
    CsvFormat.moxfield => 'Moxfield',
    CsvFormat.archidekt => 'Archidekt',
  };
}

abstract final class CollectionCsv {
  static const ligaHeader = [
    'Edicao (PTBR)',
    'Edicao (EN)',
    'Edicao (Sigla)',
    'Card (PT)',
    'Card (EN)',
    'Quantidade',
    'Qualidade (M NM SP MP HP D)',
    'Idioma (BR EN DE ES FR IT JP KO RU TW)',
    'Raridade (M R U C)',
    'Cor (W U B R G M A L)',
    'Extras',
    'Card #',
    'Comentario',
  ];
  static const englishLanguages = {
    'en': 'English',
    'pt': 'Portuguese',
    'de': 'German',
    'es': 'Spanish',
    'fr': 'French',
    'it': 'Italian',
    'ja': 'Japanese',
    'ko': 'Korean',
    'ru': 'Russian',
    'zhs': 'Chinese Simplified',
    'zht': 'Chinese Traditional',
  };
  static String printingGroup(CollectionCard c) {
    final raw = c.metadata;
    final effects = (raw['frame_effects'] as List? ?? []).cast<String>();
    final variant = raw['border_color'] == 'borderless'
        ? 'borderless'
        : effects.contains('extendedart')
        ? 'extendedart'
        : effects.contains('showcase')
        ? 'showcase'
        : '';
    return '${c.setCode}:$variant';
  }

  // Alias codes observed in the user's LigaMagic export. Variant codes remain editable.
  static String ligaCode(CollectionCard c) {
    final base =
        const {
          'apc': 'ap',
          'inv': 'in',
          'dis': 'di',
          '4ed': '4e',
          'mrd': 'mi',
          'vis': 'vi',
        }[c.setCode] ??
        c.setCode;
    return const {
          'bro:borderless': 'blbro',
          '2x2:borderless': 'bl2x2',
          'lci:extendedart': 'ealci',
          'dsc:extendedart': 'eadsc',
          'mom:extendedart': 'exmom',
          'woe:showcase': 'swoe',
          'dmu:showcase': 'sgdmu',
          'mat:showcase': 'bfmat',
        }[printingGroup(c)] ??
        base;
  }

  static String field(Object? value) {
    final s = value?.toString() ?? '';
    return s.contains(RegExp('[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  static Uint8List encode(
    List<CollectionCard> cards,
    CsvFormat format, {
    Map<String, String> ligaCodes = const {},
    String unknownLanguage = '',
    Map<String, String> englishNames = const {},
  }) {
    final header = switch (format) {
      CsvFormat.ligaMagic => ligaHeader,
      CsvFormat.moxfield => [
        'Count',
        'Tradelist Count',
        'Name',
        'Edition',
        'Condition',
        'Language',
        'Foil',
        'Tags',
        'Last Modified',
        'Collector Number',
        'Alter',
        'Proxy',
        'Purchase Price',
      ],
      _ => [
        'Quantity',
        'Name',
        'Set Name',
        'Set Code',
        'Collector Number',
        'Foil',
        'Finish',
        'Language',
        'Condition',
        'Scryfall ID',
      ],
    };
    final lines = <List<Object?>>[header];
    for (final c in cards) {
      final englishName =
          englishNames[c.scryfallId] ??
          c.metadata['name'] as String? ??
          (c.language == 'en' ? c.name : null);
      if (englishName == null || englishName.isEmpty)
        throw StateError('Nome em inglês ausente: ${c.name}');
      final lang = c.language == 'und' ? unknownLanguage : c.language;
      final condition = c.condition == CardCondition.unspecified
          ? ''
          : c.condition.name.toUpperCase();
      final finish = switch (c.finish) {
        CardFinish.nonfoil => '',
        CardFinish.foil => 'foil',
        CardFinish.etched => 'etched',
      };
      lines.add(switch (format) {
        CsvFormat.ligaMagic => [
          '',
          c.setName,
          ligaCodes[printingGroup(c)] ?? ligaCode(c),
          '',
          englishName,
          c.quantity,
          const {'lp': 'SP', 'dmg': 'D'}[c.condition.name] ?? condition,
          const {
                'pt': 'BR',
                'en': 'EN',
                'de': 'DE',
                'es': 'ES',
                'fr': 'FR',
                'it': 'IT',
                'ja': 'JP',
                'ko': 'KO',
                'ru': 'RU',
                'zht': 'TW',
              }[lang] ??
              '',
          const {
                'mythic': 'M',
                'rare': 'R',
                'uncommon': 'U',
                'common': 'C',
              }[c.rarity] ??
              '',
          c.typeLine.contains('Land')
              ? 'L'
              : c.colors.length > 1
              ? 'M'
              : c.colors.isNotEmpty
              ? c.colors.first
              : 'A',
          c.finish == CardFinish.etched
              ? 'Foil, Etched'
              : c.foil
              ? 'Foil'
              : '',
          c.collectorNumber,
          'Scryfall: ${c.scryfallId}',
        ],
        CsvFormat.moxfield => [
          c.quantity,
          0,
          englishName,
          c.setCode,
          condition,
          englishLanguages[lang] ?? '',
          finish,
          '',
          '',
          c.collectorNumber,
          '',
          '',
          '',
        ],
        _ => [
          c.quantity,
          englishName,
          c.setName,
          c.setCode,
          c.collectorNumber,
          c.foil ? 'true' : 'false',
          c.finish.name,
          lang,
          condition,
          c.scryfallId,
        ],
      });
    }
    // UTF-8 BOM supports accents in spreadsheet apps; RFC 4180 quoting preserves commas and DFC names.
    return Uint8List.fromList(
      utf8.encode(
        '\ufeff${lines.map((r) => r.map(field).join(',')).join('\r\n')}\r\n',
      ),
    );
  }
}
