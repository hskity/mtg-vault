import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'recognition_test.dart' show FakeApi, reading;

class TimedModeApi extends FakeApi {
  int calls = 0;
  @override
  Future<ScryfallResult<CardPrint?>> exactPrint(
    String set,
    String number,
    String language,
  ) async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 4));
    return super.exactPrint(set, number, language);
  }

  @override
  Future<ScryfallResult<List<CardPrint>>> possibleReprints(
    CardPrint card,
  ) async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 4));
    return super.possibleReprints(card);
  }

  @override
  Future<ScryfallResult<List<CardPrint>>> searchPrints(
    String query, {
    int maxPages = 4,
  }) async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 4));
    return super.searchPrints(query, maxPages: maxPages);
  }
}

void main() {
  test(
    'Medição comparativa dos três modos com o mesmo lote e atraso de API controlado',
    () async {
      final report = <String, Object>{};
      for (final profile in ScanProfile.values) {
        final api = TimedModeApi();
        final samples = <int>[];
        var pending = 0, strong = 0;
        for (var i = 0; i < 30; i++) {
          final footer = i % 3 == 0
              ? 'C 149 M11 EN'
              : i % 3 == 1
              ? ''
              : '149/249 146/249 M11 EN';
          final timer = Stopwatch()..start();
          final result = await PrintResolver(api).resolve(
            reading(footer),
            profile: profile,
            deferVisualComparison: true,
          );
          samples.add(timer.elapsedMicroseconds);
          if (result.suggestedPrint == null) pending++;
          if (result.exactEvidence) strong++;
        }
        samples.sort();
        report[profile.name] = {
          'attempts': 30,
          'median_us': samples[14],
          'p95_us': samples[28],
          'api_calls': api.calls,
          'requires_review': pending,
          'strong_evidence': strong,
        };
        if (profile == ScanProfile.rigorous) expect(pending, 20);
        api.close();
      }
      expect(
        (report['fast'] as Map)['api_calls'],
        lessThanOrEqualTo((report['balanced'] as Map)['api_calls'] as int),
      );
      expect(
        (report['balanced'] as Map)['api_calls'],
        lessThan((report['rigorous'] as Map)['api_calls'] as int),
      );
      print('MTG_MODES ${jsonEncode(report)}');
      final output = Platform.environment['MTG_MODES_OUTPUT'];
      if (output != null)
        await File(
          output,
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    },
  );
}
