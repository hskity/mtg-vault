import 'package:flutter/foundation.dart';

import '../data/official_images.dart';
import '../data/edition_library.dart';
import 'scan_profile.dart';
import '../data/scryfall_client.dart';
import '../domain/card_print.dart';
import 'evidence.dart';
import 'ocr_service.dart';
import 'visual_comparison.dart';

class PrintCandidate {
  const PrintCandidate(this.card, this.confidence, this.reason);
  final CardPrint card;
  final double confidence;
  final String reason;
}

class Recognition {
  const Recognition(
    this.candidates, {
    this.exactEvidence = false,
    this.stale = false,
    this.warning,
    this.requireReview = false,
    this.deferredPrintCheck = false,
    this.uniquePrintVerified = false,
  });
  final List<PrintCandidate> candidates;
  final bool exactEvidence,
      stale,
      requireReview,
      deferredPrintCheck,
      uniquePrintVerified;
  final String? warning;

  /// A suggestion needs a unique best printing by recognition evidence.
  /// Equal evidence stays unresolved, including treatments sharing the same art.
  CardPrint? get suggestedPrint {
    if (candidates.isEmpty || requireReview) return null;
    final ranked = List<PrintCandidate>.of(candidates)
      ..sort((a, b) => b.confidence.compareTo(a.confidence));
    final best = ranked.first;
    final plausible = ranked
        .where((c) => best.confidence - c.confidence <= .001)
        .toList();
    if (plausible.map((c) => c.card.id).toSet().length != 1) return null;
    return best.card;
  }

  /// Elegibilidade para modo rápido; o resolvedor não grava a coleção.
  bool get eligibleForAuto =>
      candidates.length == 1 &&
      (exactEvidence || uniquePrintVerified) &&
      !stale &&
      candidates.single.confidence >= .97;
}

class PrintResolver {
  const PrintResolver(this.api);
  final ScryfallClient api;

  bool _nameAgrees(String? name, CardPrint card) {
    if (name == null || canonicalName(name).isEmpty) return false;
    return card.recognitionNames.any(
      (value) => canonicalName(value) == canonicalName(name),
    );
  }

  Future<Recognition?> _verifyUnique(
    List<CardPrint> cards,
    CardEvidence evidence,
    void Function() checkCurrent, {
    required bool stale,
    bool aliasVerified = false,
  }) async {
    if (stale ||
        evidence.conflicting ||
        evidence.numberCorrected ||
        cards.length != 1 ||
        (!aliasVerified && !_nameAgrees(evidence.name, cards.single)))
      return null;
    final candidate = cards.single;
    if ((evidence.setCode != null && evidence.setCode != candidate.setCode) ||
        (evidence.number != null &&
            evidence.number != canonicalNumber(candidate.collectorNumber)))
      return null;
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(candidate.oracleId))
      return null;
    try {
      final all = await api.searchPrints(
        'oracleid:${candidate.oracleId} lang:en',
      );
      checkCurrent();
      if (all.stale ||
          all.value.any(
            (c) =>
                !c.isPaper ||
                c.language != 'en' ||
                c.oracleId != candidate.oracleId,
          ))
        return null;
      final byId = {for (final c in all.value) c.id: c};
      if (byId.length != 1 || !byId.containsKey(candidate.id)) return null;
      return Recognition([
        PrintCandidate(
          byId.values.single,
          .97,
          'Única impressão física em inglês verificada no catálogo completo.',
        ),
      ], uniquePrintVerified: true);
    } on ResolutionSuperseded {
      rethrow;
    } catch (_) {
      checkCurrent();
      return null;
    }
  }

  Future<Recognition> resolve(
    OcrReading reading, {
    bool deferVisualComparison = false,
    bool Function()? stillCurrent,
    ScanProfile? profile,
    EditionLibrary? library,
    List<CardPrint> visualCandidates = const [],
  }) async {
    void checkCurrent() {
      if (stillCurrent != null && !stillCurrent()) {
        throw const ResolutionSuperseded();
      }
    }

    checkCurrent();
    final evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
    final local = library?.candidates(evidence) ?? <CardPrint>[];
    if (local.isNotEmpty && !evidence.conflicting) {
      final complete =
          evidence.name != null &&
          evidence.setCode != null &&
          evidence.number != null &&
          !evidence.numberCorrected;
      final localStale = local.any(
        (c) => library!.snapshots[c.setCode]?.stale == true,
      );
      // A selected edition is partial coverage; confirm global singleton only through a complete query.
      if (!complete && !localStale) {
        final single = await _verifyUnique(
          local,
          evidence,
          checkCurrent,
          stale: false,
        );
        if (single != null) return single;
      }
      // Preferred data is only a prior; incomplete evidence always stays inferred.
      if (profile != ScanProfile.rigorous) {
        return Recognition(
          local
              .map(
                (c) => PrintCandidate(
                  c,
                  complete ? .97 : .65,
                  'Dados locais; confira edição e possíveis reimpressões.',
                ),
              )
              .toList(),
          exactEvidence: complete,
          deferredPrintCheck:
              profile == ScanProfile.balanced || profile == ScanProfile.fast,
          stale: localStale,
          requireReview:
              (profile == ScanProfile.rigorous && local.length != 1) ||
              (profile == ScanProfile.fast && (!complete || local.length != 1)),
          warning:
              'Busca nas edições locais. ${localStale ? "Dados vencidos; confira na revisão." : ""}',
        );
      }
    }
    var stale = false;
    if (evidence.setCode != null &&
        evidence.number != null &&
        !evidence.conflicting) {
      // Idioma não impede reconhecer a edição; ausência permanece não identificada.
      final exact = await api.exactPrint(
        evidence.setCode!,
        evidence.number!,
        'en',
      );
      checkCurrent();
      stale = exact.stale;
      final card = exact.value;
      if (card != null &&
          card.isPaper &&
          (evidence.name == null || _nameAgrees(evidence.name, card))) {
        if (profile == ScanProfile.fast) {
          return Recognition(
            [
              PrintCandidate(
                card,
                .88,
                'Rodapé compatível; reimpressões não verificadas no modo rápido.',
              ),
            ],
            stale: stale,
            deferredPrintCheck: true,
            warning: 'Impressão sugerida para revisão.',
          );
        }
        final completeFooter =
            _nameAgrees(evidence.name, card) && !evidence.numberCorrected;
        if (profile == ScanProfile.balanced && completeFooter && !stale) {
          return Recognition(
            [
              PrintCandidate(
                card,
                .97,
                'Nome, edição e número concordam; verificação de reimpressões adiada.',
              ),
            ],
            exactEvidence: true,
            deferredPrintCheck: true,
            warning: 'Confira possíveis reimpressões na revisão.',
          );
        }
        try {
          final reprints = await api.possibleReprints(card);
          checkCurrent();
          stale = stale || reprints.stale;
          if (reprints.value.isNotEmpty) {
            return Recognition(
              [
                PrintCandidate(
                  card,
                  .88,
                  'Rodapé compatível; reimpressões semelhantes existem.',
                ),
                ...reprints.value.map(
                  (other) => PrintCandidate(
                    other,
                    .80,
                    'Possível reimpressão com a mesma arte.',
                  ),
                ),
              ],
              stale: stale,
              requireReview: profile == ScanProfile.rigorous,
              warning:
                  'Encontramos mais de uma possibilidade. Confira edição, símbolo e detalhes da impressão.',
            );
          }
          final complete =
              _nameAgrees(evidence.name, card) && !evidence.numberCorrected;
          return Recognition(
            [
              PrintCandidate(
                card,
                complete ? .97 : .88,
                complete
                    ? 'Nome, set e número concordam.'
                    : evidence.numberCorrected
                    ? 'Número corrigido de OCR; impressão sugerida.'
                    : 'Set e número concordam; confira o nome.',
              ),
            ],
            exactEvidence: complete,
            requireReview:
                profile == ScanProfile.rigorous && (!complete || stale),
            stale: stale,
          );
        } on ResolutionSuperseded {
          rethrow;
        } catch (_) {
          checkCurrent();
          return Recognition(
            [PrintCandidate(card, .85, 'Set e número compatíveis.')],
            requireReview: profile == ScanProfile.rigorous,
            stale: stale,
            warning:
                'Não foi possível verificar reimpressões semelhantes. Confirmação manual obrigatória.',
          );
        }
      }
    }
    if (evidence.name == null) {
      return const Recognition(
        [],
        warning:
            'Nome e impressão não puderam ser determinados. Use a busca manual.',
      );
    }
    final safeName = evidence.name!.replaceAll('"', '').replaceAll('\\', '');
    final found = await api.searchPrints(
      '"$safeName" lang:en${evidence.setCode == null ? '' : ' set:${evidence.setCode}'}',
    );
    checkCurrent();
    stale = stale || found.stale;
    var cards = found.value
        .where((c) => c.isPaper && c.language == 'en')
        .toList();
    var aliasVerified = false;
    // Local visual results can supplement candidates, never establish a print alone.
    final visualMatches = visualCandidates
        .where(
          (c) =>
              c.language == 'en' &&
              _nameAgrees(evidence.name, c) &&
              (evidence.setCode == null || c.setCode == evidence.setCode) &&
              (evidence.number == null ||
                  canonicalNumber(c.collectorNumber) == evidence.number),
        )
        .toList();
    if (visualMatches.isNotEmpty) cards = [...cards, ...visualMatches];
    if (cards.isEmpty && profile != ScanProfile.fast) {
      final fuzzy = await api.fuzzyName(evidence.name!);
      checkCurrent();
      stale = stale || fuzzy.stale;
      if (fuzzy.value != null) {
        final prints = await api.printsForOracle(fuzzy.value!.oracleId);
        checkCurrent();
        stale = stale || prints.stale;
        cards = prints.value
            .where((c) => c.isPaper && c.language == 'en')
            .toList();
        aliasVerified =
            _nameAgrees(evidence.name, fuzzy.value!) && !prints.stale;
      }
    }
    final single = await _verifyUnique(
      cards,
      evidence,
      checkCurrent,
      stale: stale,
      aliasVerified: aliasVerified,
    );
    if (single != null) return single;
    // New scanner reads assume English; variants remain separate printing IDs.
    var ranked = cards.map((card) {
      var score = _nameAgrees(evidence.name, card) ? .55 : .35;
      if (evidence.setCode == card.setCode) score += .17;
      if (evidence.number != null &&
          canonicalNumber(card.collectorNumber) == evidence.number)
        score += .12;
      if (evidence.language == card.language) score += .05;
      return PrintCandidate(
        card,
        score,
        'Candidato por nome e características; confira a impressão.',
      );
    }).toList()..sort((a, b) => b.confidence.compareTo(a.confidence));
    // Preserve Scryfall print IDs, including treatments sharing art and footer.
    final seen = <String>{};
    ranked = ranked.where((candidate) {
      final c = candidate.card;
      return seen.add(c.id);
    }).toList();
    if (reading.photo != null && !deferVisualComparison) {
      final signature = await compute(artSignature, reading.photo!);
      final top = ranked.take(8).toList();
      final visual = await Future.wait(
        top.map((candidate) async {
          var bonus = 0.0;
          try {
            final uri = candidate.card.imageUri;
            final file = uri == null
                ? null
                : await OfficialImages.load(
                    uri,
                  ).timeout(const Duration(seconds: 3));
            if (file != null) {
              final reference = await compute(
                artSignature,
                await file.readAsBytes(),
              );
              bonus = .06 * signatureSimilarity(signature, reference);
            }
          } on ResolutionSuperseded {
            rethrow;
          } catch (_) {
            checkCurrent();
            /* Evidência visual opcional. */
          }
          return PrintCandidate(
            candidate.card,
            (candidate.confidence + bonus).clamp(0, .94).toDouble(),
            candidate.reason,
          );
        }),
      );
      ranked.replaceRange(0, top.length, visual);
      ranked.sort((a, b) => b.confidence.compareTo(a.confidence));
    }
    return Recognition(
      ranked,
      requireReview:
          evidence.conflicting ||
          profile == ScanProfile.rigorous ||
          (profile == ScanProfile.fast &&
              (ranked.length != 1 || ranked.first.confidence < .85)),
      stale: stale,
      warning: evidence.conflicting
          ? 'OCR trouxe informações conflitantes. Escolha a impressão manualmente.'
          : ranked.length > 1
          ? 'Encontramos mais de uma possibilidade.'
          : 'Confirme a edição e o número antes de adicionar.',
    );
  }
}

/// Stops follow-up queries after a scan is skipped, paused or expires.
class ResolutionSuperseded implements Exception {
  const ResolutionSuperseded();
}
