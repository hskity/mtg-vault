import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';

class EmptyCache implements ApiCache {
  @override
  Future<CacheEntry?> readCache(String key) async => null;
  @override
  Future<void> writeCache(String key, CacheEntry entry) async {}
}

CardPrint fixture(String id, String set) => CardPrint({
  'id': id,
  'oracle_id': '00000000-0000-0000-0000-000000000001',
  'name': 'Lightning Bolt',
  'set': set,
  'set_name': set,
  'collector_number': '149',
  'lang': 'en',
  'games': ['paper'],
  'finishes': ['nonfoil', 'foil'],
  'illustration_id': 'same-art',
});

class FakeApi extends ScryfallClient {
  FakeApi({this.reprints = false, this.failReprints = false})
    : super(cache: EmptyCache());
  final bool reprints, failReprints;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async => ScryfallResult(fixture('original', 'm11'));
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async {
    if (failReprints) throw const ScryfallException('offline');
    return ScryfallResult(reprints ? [fixture('list', 'plst')] : <CardPrint>[]);
  }

  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async =>
      ScryfallResult([fixture('original', 'm11'), fixture('other', 'clb')]);
}

OcrReading reading(String footer, {String name = 'Lightning Bolt'}) =>
    OcrReading('$name\n$footer', [
      OcrLine(name, .05, .05),
      OcrLine(footer, .92, .05),
    ]);

class MultilingualApi extends FakeApi {
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async => ScryfallResult([
    fixture('en-print', 'm11'),
    CardPrint({...fixture('pt-print', 'm11').raw, 'lang': 'pt'}),
  ]);
}

class VariantApi extends FakeApi {
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async => ScryfallResult([
    fixture('regular', 'm11'),
    CardPrint({
      ...fixture('confetti', 'm11').raw,
      'promo_types': ['confettifoil'],
      'finishes': ['foil'],
      'prices': {'usd_foil': '100'},
    }),
  ]);
}

void main() {
  test(
    'Set de letras é extraído sem idioma; scanner conserva apenas impressões em inglês',
    () async {
      expect(CardEvidence.fromReading(reading('C 0149 DSK')).setCode, 'dsk');
      final api = MultilingualApi();
      final result = await PrintResolver(api).resolve(reading('149/249'));
      expect(result.candidates.map((c) => c.card.language), ['en']);
      api.close();
    },
  );
  test('Rodapé moderno normaliza zeros e preserva collector suffix', () {
    final e = CardEvidence.fromReading(reading('C 00149★ M11 EN'));
    expect(e.number, '149★');
    expect(e.setCode, 'm11');
    expect(e.language, 'en');
  });
  test('Collector clássico não confunde ano de copyright', () {
    final e = CardEvidence.fromReading(reading('149/249 © 2010 Wizards'));
    expect(e.number, '149');
    expect(e.setCode, isNull);
    expect(CardEvidence.fromReading(reading('© 2010 Wizards')).number, isNull);
  });
  test('Evidências conflitantes bloqueiam identificação exata', () async {
    final r = reading('149/249 146/249 M11 EN');
    expect(CardEvidence.fromReading(r).conflicting, true);
    final api = FakeApi();
    expect((await PrintResolver(api).resolve(r)).eligibleForAuto, false);
    api.close();
  });
  test('Nome, set, collector e idioma consistentes são elegíveis', () async {
    final api = FakeApi();
    final result = await PrintResolver(api).resolve(reading('C 0149 M11 EN'));
    expect(result.eligibleForAuto, true);
    expect(result.candidates.single.confidence, .97);
    api.close();
  });
  test('Idioma ausente não bloqueia impressão exata', () async {
    final api = FakeApi();
    final result = await PrintResolver(api).resolve(reading('C 0149 M11'));
    expect(result.eligibleForAuto, true);
    api.close();
  });
  test(
    'Variações com mesma arte e número mantêm Scryfall IDs distintos',
    () async {
      final api = VariantApi();
      final result = await PrintResolver(api).resolve(reading('149/249'));
      expect(result.candidates.map((c) => c.card.id), ['regular', 'confetti']);
      expect(result.suggestedPrint, isNull);
      expect(result.exactEvidence, isFalse);
      api.close();
    },
  );
  test('Título alternativo abaixo do topo ainda pode fornecer o nome', () {
    final evidence = CardEvidence.fromReading(
      OcrReading('', [
        const OcrLine('Lightning Bolt', .26, .08),
        const OcrLine('C 149 M11 EN', .91, .04),
      ]),
    );
    expect(evidence.name, 'Lightning Bolt');
    expect(evidence.setCode, 'm11');
  });
  test(
    'Reimpressões semelhantes ou falha ao verificá-las exigem escolha',
    () async {
      final api = FakeApi(reprints: true);
      final result = await PrintResolver(api).resolve(reading('C 0149 M11 EN'));
      expect(result.candidates.length, 2);
      expect(result.eligibleForAuto, false);
      api.close();
      final offline = FakeApi(failReprints: true);
      expect(
        (await PrintResolver(
          offline,
        ).resolve(reading('C 0149 M11 EN'))).eligibleForAuto,
        false,
      );
      offline.close();
    },
  );
}
