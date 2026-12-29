import 'deck.dart';

/// Motor de auto-categorização funcional inspirado no Archidekt.
abstract final class DeckCategorizer {
  static const defaultCategories = [
    'Commander',
    'Ramp',
    'Draw',
    'Removal',
    'Board Wipes',
    'Protection',
    'Tutors',
    'Recursion',
    'Finishers',
    'Creatures',
    'Instants',
    'Sorceries',
    'Artifacts',
    'Enchantments',
    'Planeswalkers',
    'Battles',
    'Lands',
    'Outros',
  ];

  /// Retorna `true` para categorias de comandante ('Commander' ou 'Comandante').
  static bool isCommanderCategory(String category) {
    final lower = category.trim().toLowerCase();
    return lower == 'commander' || lower == 'comandante';
  }

  /// Ordem sugerida para exibição no construtor de decks.
  static int sortOrder(String category) {
    if (isCommanderCategory(category)) return -1;
    final index = defaultCategories.indexOf(category);
    return index >= 0 ? index : defaultCategories.length;
  }

  /// Compara categorias respeitando Comandante sempre no topo, ordem customizada e ordem padrão.
  static int compareCategories(
    String a,
    String b, {
    List<String> customOrder = const [],
  }) {
    if (a == b) return 0;
    final aCommander = isCommanderCategory(a);
    final bCommander = isCommanderCategory(b);
    if (aCommander != bCommander) {
      return aCommander ? -1 : 1;
    }
    if (aCommander && bCommander) {
      return a.toLowerCase().compareTo(b.toLowerCase());
    }

    final ia = customOrder.indexOf(a);
    final ib = customOrder.indexOf(b);
    if (ia >= 0 && ib >= 0) {
      return ia.compareTo(ib);
    }

    final hasExplicitOrder = customOrder.any(defaultCategories.contains);
    if (hasExplicitOrder) {
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
    }

    int rank(String category) {
      if (isCommanderCategory(category)) return -1;
      if (category == 'Outros') return defaultCategories.length + 1000;
      final defaultIdx = defaultCategories.indexOf(category);
      if (defaultIdx >= 0) return defaultIdx;
      final customIdx = customOrder.indexOf(category);
      if (customIdx >= 0) return defaultCategories.length + customIdx;
      return defaultCategories.length + customOrder.length + 1;
    }

    final rankDiff = rank(a).compareTo(rank(b));
    if (rankDiff != 0) return rankDiff;
    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  /// Metas de referência para Commander (100 cartas), usadas nas estatísticas.
  static const commanderTargets = <String, (int min, int max)>{
    'Lands': (35, 38),
    'Ramp': (10, 12),
    'Draw': (9, 12),
    'Removal': (8, 12),
    'Board Wipes': (2, 4),
    'Protection': (2, 5),
  };

  /// Determina categoria primária (posição 0) e secundárias com base no texto e tipo.
  static List<String> categorize({
    required String typeLine,
    required String oracleText,
    DeckZone zone = DeckZone.mainboard,
  }) {
    final types = _typeCategories(typeLine);
    if (zone == DeckZone.commander) {
      return ['Commander', ...types];
    }

    final lowerType = typeLine.toLowerCase();
    final lowerText = oracleText.toLowerCase();
    final functional = <String>[];

    if (lowerType.contains('land')) {
      if (_isLandRamp(lowerText)) {
        functional.add('Ramp');
      }
      return ['Lands', ...functional];
    }

    if (_isBoardWipe(lowerText)) functional.add('Board Wipes');
    if (_isTutor(lowerText)) functional.add('Tutors');
    if (_isRamp(lowerText)) functional.add('Ramp');
    if (_isDraw(lowerText)) functional.add('Draw');
    if (_isRemoval(lowerText) && !functional.contains('Board Wipes')) {
      functional.add('Removal');
    }
    if (_isProtection(lowerText)) functional.add('Protection');
    if (_isRecursion(lowerText)) functional.add('Recursion');
    if (_isFinisher(lowerText)) functional.add('Finishers');

    final ordered = <String>{...functional, ...types};
    if (ordered.isEmpty) ordered.add('Outros');
    return ordered.toList(growable: false);
  }

  static String primaryTypeGroup(String typeLine) {
    final lower = typeLine.toLowerCase();
    if (lower.contains('land')) return 'Lands';
    if (lower.contains('creature')) return 'Creatures';
    if (lower.contains('planeswalker')) return 'Planeswalkers';
    if (lower.contains('battle')) return 'Battles';
    if (lower.contains('instant')) return 'Instants';
    if (lower.contains('sorcery')) return 'Sorceries';
    if (lower.contains('artifact')) return 'Artifacts';
    if (lower.contains('enchantment')) return 'Enchantments';
    return 'Outros';
  }

  static List<String> _typeCategories(String typeLine) {
    final lower = typeLine.toLowerCase();
    final result = <String>[];
    if (lower.contains('creature')) result.add('Creatures');
    if (lower.contains('instant')) result.add('Instants');
    if (lower.contains('sorcery')) result.add('Sorceries');
    if (lower.contains('artifact')) result.add('Artifacts');
    if (lower.contains('enchantment')) result.add('Enchantments');
    if (lower.contains('planeswalker')) result.add('Planeswalkers');
    if (lower.contains('battle')) result.add('Battles');
    if (lower.contains('land')) result.add('Lands');
    return result;
  }

  static bool _isLandRamp(String text) =>
      text.contains('search your library for a') && text.contains('land');

  static bool _isRamp(String text) =>
      text.contains('add {') ||
      text.contains('add one mana') ||
      text.contains('add two mana') ||
      text.contains('add three mana') ||
      text.contains('treasure token') ||
      (text.contains('search your library for') && text.contains('land card')) ||
      text.contains('put a land card from your hand onto the battlefield');

  static bool _isDraw(String text) =>
      text.contains('draw a card') ||
      text.contains('draw two cards') ||
      text.contains('draw three cards') ||
      text.contains('draw x cards') ||
      text.contains('draws a card') ||
      text.contains('investigate') ||
      text.contains('connive') ||
      (text.contains('exile the top') && text.contains('you may play'));

  static bool _isBoardWipe(String text) =>
      text.contains('destroy all') ||
      text.contains('exile all') ||
      text.contains('return all') && text.contains('owners\' hands') ||
      text.contains('each creature gets -');

  static bool _isRemoval(String text) =>
      text.contains('destroy target') ||
      text.contains('exile target') ||
      text.contains('counter target') ||
      text.contains('return target') && text.contains('owner\'s hand') ||
      text.contains('target creature gets -') ||
      RegExp(r'deals \d+ damage to (any|target)').hasMatch(text);

  static bool _isTutor(String text) =>
      text.contains('search your library for a card') ||
      text.contains('search your library for an artifact') ||
      text.contains('search your library for a creature') ||
      text.contains('search your library for an instant') ||
      text.contains('search your library for an enchantment');

  static bool _isProtection(String text) =>
      text.contains('hexproof') ||
      text.contains('indestructible') ||
      text.contains('shroud') ||
      text.contains('ward ') ||
      text.contains('protection from') ||
      text.contains('phase out');

  static bool _isRecursion(String text) =>
      (text.contains('from your graveyard to the battlefield') ||
          text.contains('from your graveyard to your hand') ||
          text.contains('flashback') ||
          text.contains('unearth') ||
          text.contains('escape'));

  static bool _isFinisher(String text) =>
      text.contains('you win the game') ||
      text.contains('extra turn') ||
      (text.contains('creatures you control get +') &&
          text.contains('trample'));
}

class ParsedDeckEntry {
  const ParsedDeckEntry({
    required this.quantity,
    required this.name,
    this.setCode,
    this.collectorNumber,
    this.scryfallId,
    required this.zone,
    this.category,
    this.categories = const [],
  });

  final int quantity;
  final String name;
  final String? setCode;
  final String? collectorNumber;
  final String? scryfallId;
  final DeckZone zone;
  final String? category;
  final List<String> categories;
}

/// Parser e exportador compatível com Archidekt, Moxfield, ManaBox, LigaMagic e MTGA.
abstract final class DeckListCodec {
  static final _leadingQty = RegExp(r'^(\d+)\s*x?\s+(.+)$');
  static final _archidektTag = RegExp(r'\^[^^]+\^');
  static final _foilMarker = RegExp(r'\s+\*[fFeEaA]\*(?=\s|$)');
  static final _ligaLeadingSet = RegExp(r'^\[([a-zA-Z0-9]{2,8})\]\s+(.+)$');
  static final _trailingCategory = RegExp(r'\s*(?:\[([^\]]+)\]|#([^\n]+))$');
  static final _trailingSetNum = RegExp(
    r'\s*\(([a-zA-Z0-9]{2,8})\)(?:\s+([a-zA-Z0-9★-]+))?$',
  );

  /// Detecta automaticamente se o conteúdo é CSV (ManaBox/LigaMagic/Moxfield) ou texto.
  static List<ParsedDeckEntry> parse(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const [];
    final firstLine = trimmed.split('\n').first.trim();
    if (_looksLikeCsvHeader(firstLine)) {
      return _parseCsv(trimmed);
    }
    return _parseText(trimmed);
  }

  /// Converte texto bruto de OCR (foto de lista) em entradas de deck, aceitando linhas com ou sem quantidade.
  static List<ParsedDeckEntry> parseOcrText(String rawOcr) {
    final normalized = StringBuffer();
    for (final raw in rawOcr.split('\n')) {
      var line = raw.trim();
      if (line.length < 2) continue;
      // Corrige confusões comuns de OCR no início da linha: "l Sol Ring" -> "1 Sol Ring", "• Sol Ring" -> "1 Sol Ring"
      line = line.replaceFirst(RegExp(r'^[•\-\*]+\s*'), '1 ');
      line = line.replaceFirst(RegExp(r'^[lI|]\s+(?=[A-Za-z])'), '1 ');
      final lower = line.toLowerCase();
      final isHeader =
          lower == 'commander' ||
          lower == 'comandante' ||
          lower == 'sideboard' ||
          lower == 'maybeboard' ||
          lower == 'mainboard' ||
          lower == 'deck' ||
          line.startsWith('//') ||
          line.startsWith('#');
      if (isHeader || _leadingQty.hasMatch(line)) {
        normalized.writeln(line);
      } else if (RegExp(r'^[A-Za-zÀ-ÿ]').hasMatch(line) &&
          !RegExp(r'^\d+$').hasMatch(line)) {
        normalized.writeln('1 $line');
      }
    }
    return _parseText(normalized.toString());
  }

  static bool _looksLikeCsvHeader(String line) {
    final lower = line.toLowerCase();
    final hasDelimiter = lower.contains(',') || lower.contains(';');
    if (!hasDelimiter) return false;
    return lower.contains('name') ||
        lower.contains('nome') ||
        lower.contains('carta') ||
        lower.contains('scryfall id');
  }

  static List<ParsedDeckEntry> _parseText(String input) {
    final entries = <ParsedDeckEntry>[];
    var currentZone = DeckZone.mainboard;
    String? sectionCategory;

    for (final rawLine in input.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;

      final lower = line.toLowerCase();
      if (lower == 'commander' ||
          lower == 'comandante' ||
          lower == '// commander' ||
          lower == '// comandante' ||
          lower == 'commander:' ||
          lower == 'comandante:') {
        currentZone = DeckZone.commander;
        sectionCategory = null;
        continue;
      }
      if (lower == 'sideboard' ||
          lower == '// sideboard' ||
          lower == 'sideboard:') {
        currentZone = DeckZone.sideboard;
        sectionCategory = null;
        continue;
      }
      if (lower == 'maybeboard' ||
          lower == 'considerando' ||
          lower == '// maybeboard' ||
          lower == 'maybeboard:') {
        currentZone = DeckZone.maybeboard;
        sectionCategory = null;
        continue;
      }
      if (lower == 'deck' ||
          lower == 'mainboard' ||
          lower == 'deck principal' ||
          lower == '// mainboard' ||
          lower == '// deck') {
        currentZone = DeckZone.mainboard;
        sectionCategory = null;
        continue;
      }
      if (line.startsWith('//') || line.startsWith('#')) {
        final header = line.replaceFirst(RegExp(r'^[/#]+\s*'), '').trim();
        if (header.isNotEmpty && !_isMetadataComment(header)) {
          sectionCategory = _mapSectionCategory(header);
        }
        continue;
      }

      // Remove marcadores de foil (*F*, *E*, *A*) e color tags do Archidekt (^Tag,#hex^)
      line = line
          .replaceAll(_archidektTag, '')
          .replaceAll(_foilMarker, '')
          .trim();

      final qtyMatch = _leadingQty.firstMatch(line);
      if (qtyMatch == null) continue;
      final qty = int.tryParse(qtyMatch.group(1)!) ?? 1;
      var rest = qtyMatch.group(2)!.trim();

      // Categorias inline: [Ramp], [Ramp,Artifacts], [Commander{top}] ou #Ramp
      final parsedCategories = <String>[];
      final catMatch = _trailingCategory.firstMatch(rest);
      if (catMatch != null) {
        final rawCat = (catMatch.group(1) ?? catMatch.group(2) ?? '').trim();
        rest = rest.substring(0, catMatch.start).trim();
        for (final part in rawCat.split(',')) {
          final clean = part.replaceAll(RegExp(r'\{[^}]*\}'), '').trim();
          if (clean.isNotEmpty) parsedCategories.add(clean);
        }
      }

      // LigaMagic às vezes coloca [SET] antes do nome: "1 [CMM] Sol Ring"
      String? setCode;
      String? collectorNumber;
      final ligaMatch = _ligaLeadingSet.firstMatch(rest);
      if (ligaMatch != null) {
        setCode = ligaMatch.group(1)!.toLowerCase();
        rest = ligaMatch.group(2)!.trim();
      }

      // Moxfield / Archidekt / ManaBox / MTGA: "Sol Ring (CMM) 410"
      final setNumMatch = _trailingSetNum.firstMatch(rest);
      if (setNumMatch != null) {
        setCode = setNumMatch.group(1)!.toLowerCase();
        collectorNumber = setNumMatch.group(2);
        rest = rest.substring(0, setNumMatch.start).trim();
      }

      // Remove sufixos como "(Foil)" da LigaMagic
      rest = rest.replaceAll(RegExp(r'\s*\((foil|etched)\)$', caseSensitive: false), '').trim();
      if (rest.isEmpty) continue;

      final primaryCat = parsedCategories.isNotEmpty
          ? parsedCategories.first
          : sectionCategory;

      entries.add(
        ParsedDeckEntry(
          quantity: qty < 1 ? 1 : qty,
          name: rest,
          setCode: setCode,
          collectorNumber: collectorNumber,
          zone: currentZone,
          category: primaryCat,
          categories: parsedCategories.isNotEmpty
              ? parsedCategories
              : [if (primaryCat != null) primaryCat],
        ),
      );
    }
    return entries;
  }

  static List<ParsedDeckEntry> _parseCsv(String input) {
    final lines = input.split('\n').where((l) => l.trim().isNotEmpty).toList();
    if (lines.length < 2) return const [];

    final headerLine = lines.first;
    final delimiter = headerLine.contains(';') && !headerLine.contains(',')
        ? ';'
        : ',';
    final headers = _splitCsvLine(
      headerLine,
      delimiter,
    ).map((h) => h.trim().toLowerCase()).toList();

    int colIndex(List<String> candidates) {
      for (final candidate in candidates) {
        final idx = headers.indexOf(candidate);
        if (idx >= 0) return idx;
      }
      return -1;
    }

    final nameIdx = colIndex(['name', 'nome', 'carta', 'card name']);
    if (nameIdx < 0) return const [];
    final qtyIdx = colIndex(['quantity', 'quantidade', 'qtd', 'count', 'qty']);
    final setIdx = colIndex(['set code', 'edition', 'edição', 'edicao', 'set']);
    final numIdx = colIndex(['collector number', 'number', 'número', 'numero']);
    final scryfallIdx = colIndex(['scryfall id', 'scryfall_id']);
    final catIdx = colIndex(['categories', 'category', 'categoria']);
    final zoneIdx = colIndex(['board', 'zone', 'zona', 'section']);

    final entries = <ParsedDeckEntry>[];
    for (var i = 1; i < lines.length; i++) {
      final cols = _splitCsvLine(lines[i], delimiter);
      if (nameIdx >= cols.length) continue;
      final name = cols[nameIdx].trim();
      if (name.isEmpty) continue;

      final qty = qtyIdx >= 0 && qtyIdx < cols.length
          ? (int.tryParse(cols[qtyIdx].trim()) ?? 1)
          : 1;
      final setCode = setIdx >= 0 && setIdx < cols.length
          ? cols[setIdx].trim().toLowerCase()
          : '';
      final collectorNumber = numIdx >= 0 && numIdx < cols.length
          ? cols[numIdx].trim()
          : '';
      final scryfallId = scryfallIdx >= 0 && scryfallIdx < cols.length
          ? cols[scryfallIdx].trim().toLowerCase()
          : '';
      final rawCats = catIdx >= 0 && catIdx < cols.length
          ? cols[catIdx].trim()
          : '';
      final parsedCats = rawCats
          .split(RegExp(r'[,|]'))
          .map((c) => c.trim())
          .where((c) => c.isNotEmpty)
          .toList();
      final rawZone = zoneIdx >= 0 && zoneIdx < cols.length
          ? cols[zoneIdx].trim().toLowerCase()
          : '';
      final zone = switch (rawZone) {
        'commander' || 'comandante' => DeckZone.commander,
        'sideboard' => DeckZone.sideboard,
        'maybeboard' || 'considerando' => DeckZone.maybeboard,
        _ => DeckZone.mainboard,
      };

      entries.add(
        ParsedDeckEntry(
          quantity: qty < 1 ? 1 : qty,
          name: name,
          setCode: setCode.isEmpty ? null : setCode,
          collectorNumber: collectorNumber.isEmpty ? null : collectorNumber,
          scryfallId: scryfallId.isEmpty ? null : scryfallId,
          zone: zone,
          category: parsedCats.isEmpty ? null : parsedCats.first,
          categories: parsedCats,
        ),
      );
    }
    return entries;
  }

  static List<String> _splitCsvLine(String line, String delimiter) {
    final result = <String>[];
    final current = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          current.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == delimiter && !inQuotes) {
        result.add(current.toString());
        current.clear();
      } else {
        current.write(ch);
      }
    }
    result.add(current.toString());
    return result;
  }

  static bool _isMetadataComment(String header) {
    final lower = header.toLowerCase();
    if (lower.startsWith('name:') ||
        lower.startsWith('nome:') ||
        lower.startsWith('deck:') ||
        lower.startsWith('deck name:') ||
        lower.startsWith('format:') ||
        lower.startsWith('formato:') ||
        lower.startsWith('tags:') ||
        lower.startsWith('description:') ||
        lower.startsWith('descrição:') ||
        lower.startsWith('notas:')) {
      return true;
    }
    final titleFormat = RegExp(r'^.+\(([^)]+)\)$').firstMatch(header);
    if (titleFormat != null &&
        DeckFormat.tryParse(titleFormat.group(1)) != null) {
      return true;
    }
    return false;
  }

  static String _mapSectionCategory(String header) {
    return switch (header.toLowerCase()) {
      'terrenos' || 'lands' => 'Lands',
      'criaturas' || 'creatures' => 'Creatures',
      'instantâneas' || 'instants' => 'Instants',
      'feitiços' || 'sorceries' => 'Sorceries',
      'artefatos' || 'artifacts' => 'Artifacts',
      'encantamentos' || 'enchantments' => 'Enchantments',
      'planeswalkers' => 'Planeswalkers',
      _ => header,
    };
  }

  static String exportText(
    Deck deck,
    List<DeckCard> cards, {
    bool includeCategories = true,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('// ${deck.name} (${deck.format.label})');
    if (deck.tags.isNotEmpty) {
      buffer.writeln('// Tags: ${deck.tags.join(', ')}');
    }

    void writeZone(DeckZone zone, String header) {
      final zoneCards = cards.where((c) => c.zone == zone).toList();
      if (zoneCards.isEmpty) return;
      buffer.writeln();
      buffer.writeln('// $header');
      for (final card in zoneCards) {
        final setPart = card.setCode.isNotEmpty
            ? ' (${card.setCode.toUpperCase()}) ${card.collectorNumber}'
            : '';
        final catPart = includeCategories && card.primaryCategory.isNotEmpty
            ? ' [${card.primaryCategory}]'
            : '';
        buffer.writeln('${card.quantity} ${card.name}$setPart$catPart');
      }
    }

    writeZone(DeckZone.commander, 'Commander');
    writeZone(DeckZone.mainboard, 'Mainboard');
    writeZone(DeckZone.sideboard, 'Sideboard');
    writeZone(DeckZone.maybeboard, 'Maybeboard');
    return buffer.toString().trimRight();
  }
}
