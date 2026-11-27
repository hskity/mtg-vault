class ExternalCardRef {
  const ExternalCardRef({
    required this.scryfallQuery,
    required this.source,
    this.scryfallId,
    this.fallbackName,
  });

  final String scryfallQuery;
  final String source;
  final String? scryfallId;
  final String? fallbackName;
}

/// Reconhece URLs ou textos arrastados do Scryfall, EDHREC, LigaMagic ou área de transferência.
abstract final class ExternalCardResolver {
  static final _uuidPattern = RegExp(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
    caseSensitive: false,
  );

  static ExternalCardRef? parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final firstLine = trimmed
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
    if (firstLine.isEmpty) return null;

    final uri = Uri.tryParse(firstLine);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final host = uri.host.toLowerCase();

      // 1. Scryfall web URL: https://scryfall.com/card/cmm/410/sol-ring
      if (host.contains('scryfall.com')) {
        final segs = uri.pathSegments;
        final cardIdx = segs.indexOf('card');
        if (cardIdx >= 0 && cardIdx + 2 < segs.length) {
          final setCode = segs[cardIdx + 1].toLowerCase();
          final number = segs[cardIdx + 2];
          final slugName = cardIdx + 3 < segs.length
              ? _slugToName(segs[cardIdx + 3])
              : null;
          return ExternalCardRef(
            scryfallQuery: 'set:$setCode number:$number',
            source: 'Scryfall',
            fallbackName: slugName,
          );
        }
        final q = uri.queryParameters['q'];
        if (q != null && q.trim().isNotEmpty) {
          return ExternalCardRef(
            scryfallQuery: q.trim(),
            source: 'Scryfall',
          );
        }
      }

      // 2. Scryfall image CDN: https://cards.scryfall.io/normal/front/a/b/<uuid>.jpg
      if (host.contains('scryfall.io')) {
        final uuid = _uuidPattern.firstMatch(uri.path)?.group(0);
        if (uuid != null) {
          return ExternalCardRef(
            scryfallQuery: 'id:$uuid',
            scryfallId: uuid.toLowerCase(),
            source: 'Scryfall',
          );
        }
      }

      // 3. EDHREC URL: https://edhrec.com/cards/sol-ring ou /commanders/atraxa-praetors-voice
      if (host.contains('edhrec.com')) {
        final segs = uri.pathSegments;
        if (segs.length >= 2 &&
            (segs[0] == 'cards' || segs[0] == 'commanders')) {
          final name = _slugToName(segs[1]);
          if (name.isNotEmpty) {
            return ExternalCardRef(
              scryfallQuery: '!"$name"',
              fallbackName: name,
              source: 'EDHREC',
            );
          }
        }
      }

      // 4. LigaMagic URL: https://www.ligamagic.com.br/?view=cards/card&card=Sol+Ring
      if (host.contains('ligamagic.com')) {
        final cardParam = uri.queryParameters['card'];
        if (cardParam != null && cardParam.trim().isNotEmpty) {
          final name = cardParam.trim();
          return ExternalCardRef(
            scryfallQuery: '!"$name"',
            fallbackName: name,
            source: 'LigaMagic',
          );
        }
      }

      return null;
    }

    // Texto simples (nome de carta ou linha "1 Sol Ring")
    final cleaned = firstLine
        .replaceFirst(RegExp(r'^\d+\s*x?\s+'), '')
        .replaceAll(RegExp(r'\s*\([^)]+\).*$'), '')
        .trim();
    if (cleaned.length < 2) return null;
    return ExternalCardRef(
      scryfallQuery: '!"$cleaned"',
      fallbackName: cleaned,
      source: 'Texto',
    );
  }

  static String _slugToName(String slug) {
    return slug
        .replaceAll(RegExp(r'[-_]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
