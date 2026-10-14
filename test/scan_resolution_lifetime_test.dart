import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'recognition_test.dart' show EmptyCache, fixture;

class LifetimeApi extends ScryfallClient {
  LifetimeApi() : super(cache: EmptyCache());
  final exact = Completer<ScryfallResult<CardPrint?>>();
  final search = Completer<ScryfallResult<List<CardPrint>>>();
  int followups = 0;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) => exact.future;
  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) => search.future;
  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async {
    followups++;
    return ScryfallResult([]);
  }

  @override
  Future<ScryfallResult<CardPrint?>> fuzzyName(String name) async {
    followups++;
    return ScryfallResult(null);
  }
}

void main() {
  test(
    'Resultado exato atrasado não inicia reimpressões após invalidar tentativa',
    () async {
      final api = LifetimeApi();
      var current = true;
      final result = PrintResolver(api).resolve(
        const OcrReading('Lightning Bolt\nC 149 M11 EN', [
          OcrLine('Lightning Bolt', .05, .05),
          OcrLine('C 149 M11 EN', .92, .05),
        ]),
        stillCurrent: () => current,
      );
      final expectation = expectLater(
        result,
        throwsA(isA<ResolutionSuperseded>()),
      );
      current = false;
      api.exact.complete(ScryfallResult(fixture('a', 'm11')));
      await expectation;
      expect(api.followups, 0);
      api.close();
    },
  );
  test(
    'Busca vazia atrasada não inicia fuzzy após invalidar tentativa',
    () async {
      final api = LifetimeApi();
      var current = true;
      final result = PrintResolver(api).resolve(
        const OcrReading('Lightning Bolt', [
          OcrLine('Lightning Bolt', .05, .05),
        ]),
        stillCurrent: () => current,
      );
      final expectation = expectLater(
        result,
        throwsA(isA<ResolutionSuperseded>()),
      );
      current = false;
      api.search.complete(ScryfallResult([]));
      await expectation;
      expect(api.followups, 0);
      api.close();
    },
  );
}
