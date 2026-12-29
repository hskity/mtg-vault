import 'package:flutter/foundation.dart';

import '../data/official_images.dart';
import '../data/edition_library.dart';
import '../data/local_catalog.dart';
import 'scan_profile.dart';
import 'printed_name_index.dart';
import 'standard_print_policy.dart';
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
    this.standardAssumed = false,
  });
  final List<PrintCandidate> candidates;
  final bool exactEvidence,
      stale,
      requireReview,
      deferredPrintCheck,
      uniquePrintVerified,
      standardAssumed;
  final String? warning;

  String? get choiceBasis => suggestedPrint == null
      ? null
      : standardAssumed
      ? 'standard_assumed'
      : uniquePrintVerified
      ? 'unique_catalogue'
      : exactEvidence
      ? 'exact_footer'
      : 'suggested';

  /// A suggestion needs a unique best printing by evidence or an explicit inventory default.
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
  const PrintResolver(this.api, {this.printedNames});
  final ScryfallClient api;
  final PrintedNameIndex? printedNames;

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

  Future<Recognition?> _resolvePrintedIdentity(
    PrintedIdentity identity,
    CardEvidence evidence,
    void Function() checkCurrent, {
    LocalCatalog? catalog,
    ScanProfile? profile,
  }) async {
    try {
      List<CardPrint> all;
      var stale = false;
      if (catalog?.hasVerifiedCompleteOracle(identity.oracleId) == true) {
        all = catalog!.printsForOracle(identity.oracleId);
      } else {
        final result = await api.searchPrints(
          'oracleid:${identity.oracleId} lang:en',
        );
        checkCurrent();
        all = result.value;
        stale = result.stale;
      }
      checkCurrent();
      if (all.isEmpty ||
          all.any(
            (c) =>
                c.oracleId != identity.oracleId ||
                c.language != 'en' ||
                !c.isPaper,
          ) ||
          !all.any((c) => _nameAgrees(identity.englishName, c)))
        return null;
      if (!stale &&
          !evidence.conflicting &&
          !evidence.numberCorrected &&
          evidence.setCode != null &&
          evidence.number != null) {
        final exact = all
            .where(
              (c) =>
                  c.setCode == evidence.setCode &&
                  canonicalNumber(c.collectorNumber) == evidence.number,
            )
            .toList();
        if (exact.length == 1)
          return Recognition([
            PrintCandidate(
              exact.single,
              .97,
              'Nome impresso associado à identidade em inglês; edição e número conferem.',
            ),
          ], exactEvidence: true);
      }
      if (profile == ScanProfile.rigorous &&
          all.map((c) => c.id).toSet().length > 1) {
        return Recognition(
          [
            for (final c in all.take(32))
              PrintCandidate(
                c,
                .65,
                'Identidade em inglês confirmada; confira a impressão no perfil rigoroso.',
              ),
          ],
          stale: stale,
          requireReview: true,
        );
      }
      return _defaultFromComplete(
        all,
        evidence,
        stale: stale,
        identityVerified: true,
      );
    } on ResolutionSuperseded {
      rethrow;
    } catch (_) {
      checkCurrent();
      return null;
    }
  }

  Future<Recognition> resolveDefaultName(
    String name, {
    bool Function()? stillCurrent,
  }) => resolve(
    OcrReading(name, [OcrLine(name, .05, .05)]),
    profile: ScanProfile.balanced,
    stillCurrent: stillCurrent,
    deferVisualComparison: true,
  );

  // Tight OCR spelling repair is separate from arbitrary fuzzy identity matches.
  bool _closeName(String name, CardPrint card) =>
      card.recognitionNames.any((n) {
        final a = canonicalName(name), b = canonicalName(n);
        if (a == b) return true;
        if (a.length < 8 || b.length < 8 || (a.length - b.length).abs() > 2)
          return false;
        var previous = List<int>.generate(b.length + 1, (i) => i);
        for (var i = 0; i < a.length; i++) {
          final next = List<int>.filled(b.length + 1, 0)..[0] = i + 1;
          for (var j = 0; j < b.length; j++) {
            final deletion = previous[j + 1] + 1, insertion = next[j] + 1;
            final substitution = previous[j] + (a[i] == b[j] ? 0 : 1);
            next[j + 1] = [
              deletion,
              insertion,
              substitution,
            ].reduce((x, y) => x < y ? x : y);
          }
          previous = next;
        }
        return previous.last <= 2 && previous.last / b.length <= .10;
      });

  Recognition _defaultFromComplete(
    List<CardPrint> cards,
    CardEvidence evidence, {
    required bool stale,
    bool identityVerified = false,
  }) {
    final byId = {
      for (final c in cards.where((c) => c.isPaper && c.language == 'en'))
        c.id: c,
    };
    final matching = byId.values
        .where((c) => _nameAgrees(evidence.name, c))
        .toList();
    // A translated or slightly repaired printed name was checked on the named response.
    final pool = matching.isNotEmpty
        ? matching
        : identityVerified
        ? byId.values.toList()
        : <CardPrint>[];
    final oracles = pool.map((c) => c.oracleId).toSet();
    final identified =
        pool.isNotEmpty &&
        oracles.length == 1 &&
        RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(oracles.single);
    if (!stale && identified) {
      // A complete identity response may arrive after an exact endpoint fails.
      // Recheck its prints before applying the user's inventory default.
      if (!evidence.conflicting &&
          !evidence.numberCorrected &&
          evidence.setCode != null &&
          evidence.number != null) {
        final exact = pool
            .where(
              (c) =>
                  c.setCode == evidence.setCode &&
                  canonicalNumber(c.collectorNumber) == evidence.number,
            )
            .toList();
        if (exact.length == 1)
          return Recognition([
            PrintCandidate(
              exact.single,
              .97,
              'Nome, edição e número conferem no catálogo completo.',
            ),
          ], exactEvidence: true);
      }
      final unique = pool.length == 1;
      final chosen = unique
          ? pool.single
          : StandardPrintPolicy.choose(
              pool,
              preferredSet: evidence.conflicting ? null : evidence.setCode,
            );
      if (chosen != null) {
        final ordered = [chosen, ...pool.where((c) => c.id != chosen.id)];
        return Recognition(
          [
            for (final c in ordered.take(32))
              PrintCandidate(
                c,
                c.id == chosen.id ? (unique ? .97 : .90) : .60,
                c.id == chosen.id
                    ? unique
                          ? 'Única impressão do nome identificado no catálogo completo.'
                          : 'Impressão básica assumida pela preferência do usuário; edição física não lida.'
                    : 'Outra impressão disponível para alterar na revisão.',
              ),
          ],
          uniquePrintVerified: unique,
          standardAssumed: !unique,
          warning: unique
              ? 'Impressão única no catálogo.'
              : pool.length > 32
              ? 'Impressão básica assumida; até 32 sugestões na revisão. Use a pesquisa para outras edições.'
              : 'Impressão básica assumida; você pode alterar.',
        );
      }
    }
    return Recognition(
      [
        for (final c in byId.values.take(32))
          PrintCandidate(c, .55, 'Identidade ou edição precisa de escolha.'),
      ],
      stale: stale,
      requireReview: true,
      warning: stale
          ? 'Catálogo vencido; confira a impressão.'
          : 'Confira a identidade ou escolha uma impressão.',
    );
  }

  Future<Recognition> _resolvePractical(
    CardEvidence evidence,
    List<CardPrint> local,
    void Function() checkCurrent, {
    LocalCatalog? catalog,
  }) async {
    final name = evidence.name;
    if (name == null) return const Recognition([], requireReview: true);
    final offline = catalog?.identity(name) ?? <CardPrint>[];
    if (offline.isNotEmpty) {
      if (!evidence.conflicting &&
          !evidence.numberCorrected &&
          evidence.setCode != null &&
          evidence.number != null) {
        final exact = offline
            .where(
              (c) =>
                  c.setCode == evidence.setCode &&
                  canonicalNumber(c.collectorNumber) == evidence.number,
            )
            .toList();
        if (exact.length == 1)
          return Recognition([
            PrintCandidate(
              exact.single,
              .97,
              'Nome, edição e número conferem no catálogo local completo.',
            ),
          ], exactEvidence: true);
      }
      return _defaultFromComplete(
        offline,
        evidence,
        stale: false,
        identityVerified: true,
      );
    }

    // A reliable footer outranks the default, including an explicitly read variant.
    if (!evidence.conflicting &&
        !evidence.numberCorrected &&
        evidence.setCode != null &&
        evidence.number != null) {
      try {
        final exact = await api.exactPrint(
          evidence.setCode!,
          evidence.number!,
          'en',
        );
        checkCurrent();
        final c = exact.value;
        if (!exact.stale &&
            c != null &&
            c.isPaper &&
            c.language == 'en' &&
            _nameAgrees(name, c)) {
          return Recognition([
            PrintCandidate(c, .97, 'Nome, edição e número concordam.'),
          ], exactEvidence: true);
        }
      } on ResolutionSuperseded {
        rethrow;
      } catch (_) {
        checkCurrent();
      }
    }
    // A local edition is incomplete: fetch the complete identity before choosing a base.
    final localMatches = local
        .where((c) => c.language == 'en' && _nameAgrees(name, c))
        .toList();
    if (localMatches.isNotEmpty &&
        localMatches.map((c) => c.oracleId).toSet().length == 1) {
      try {
        final all = await api.searchPrints(
          'oracleid:${localMatches.first.oracleId} lang:en',
        );
        checkCurrent();
        if (all.value.every((c) => c.oracleId == localMatches.first.oracleId))
          return _defaultFromComplete(all.value, evidence, stale: all.stale);
      } on ResolutionSuperseded {
        rethrow;
      } catch (_) {
        checkCurrent();
      }
    }
    final safeName = name.replaceAll('"', '').replaceAll('\\', '');
    ScryfallResult<List<CardPrint>>? found;
    try {
      // Do not restrict the identity search with a possibly misread footer set.
      found = await api.searchPrints('"$safeName" lang:en');
      checkCurrent();
      final matching = found.value
          .where((c) => c.isPaper && c.language == 'en' && _nameAgrees(name, c))
          .toList();
      if (matching.length == 1) {
        // A name search can be narrower than the Oracle identity (faces/aliases).
        // Prove a singleton through the complete identity query, without requiring OCR footer agreement.
        final all = await api.searchPrints(
          'oracleid:${matching.single.oracleId} lang:en',
        );
        checkCurrent();
        if (all.value.every((c) => c.oracleId == matching.single.oracleId))
          return _defaultFromComplete(
            all.value,
            evidence,
            stale: found.stale || all.stale,
          );
        return Recognition([
          for (final c in found.value)
            PrintCandidate(c, .55, 'Catálogo de identidade inconsistente.'),
        ], requireReview: true);
      }
      if (matching.isNotEmpty)
        return _defaultFromComplete(found.value, evidence, stale: found.stale);
    } on ResolutionSuperseded {
      rethrow;
    } catch (_) {
      checkCurrent();
    }
    try {
      final named = await api.fuzzyName(name);
      checkCurrent();
      final identity = named.value;
      if (identity != null) {
        final all = await api.searchPrints(
          'oracleid:${identity.oracleId} lang:en',
        );
        checkCurrent();
        final verified =
            _nameAgrees(name, identity) || _closeName(name, identity);
        if (all.value.every((c) => c.oracleId == identity.oracleId))
          return _defaultFromComplete(
            all.value,
            evidence,
            stale: named.stale || all.stale,
            identityVerified: verified,
          );
      }
    } on ResolutionSuperseded {
      rethrow;
    } catch (_) {
      checkCurrent();
    }
    return Recognition(
      [
        for (final c in found?.value ?? local)
          PrintCandidate(c, .35, 'Candidato não confirmado.'),
      ],
      requireReview: true,
      stale: found?.stale ?? false,
      warning: 'Identidade não confirmada; use a busca manual.',
    );
  }

  Future<Recognition> resolve(
    OcrReading reading, {
    bool deferVisualComparison = false,
    bool Function()? stillCurrent,
    ScanProfile? profile,
    EditionLibrary? library,
    LocalCatalog? catalog,
    List<CardPrint> visualCandidates = const [],
  }) async {
    void checkCurrent() {
      if (stillCurrent != null && !stillCurrent()) {
        throw const ResolutionSuperseded();
      }
    }

    checkCurrent();
    final originalName = CardEvidence.fromReading(
      reading,
      assumeEnglish: true,
    ).name;
    final englishReading = printedNames?.englishReading(reading) ?? reading;
    var evidence = CardEvidence.fromReading(
      englishReading,
      assumeEnglish: true,
    );
    var local = library?.candidates(evidence) ?? <CardPrint>[];
    // A Japanese glyph correction needs independent, uncorrected set/number proof.
    if (evidence.name != null &&
        !evidence.conflicting &&
        !evidence.numberCorrected &&
        evidence.setCode != null &&
        evidence.number != null) {
      final candidates =
          printedNames?.japaneseFooterCandidates(evidence.name!) ?? [];
      if (candidates.isNotEmpty) {
        try {
          final exact = await api.exactPrint(
            evidence.setCode!,
            evidence.number!,
            'en',
          );
          checkCurrent();
          final card = exact.value;
          if (!exact.stale &&
              card != null &&
              card.isPaper &&
              card.language == 'en' &&
              candidates.any((c) => c.oracleId == card.oracleId) &&
              card.setCode == evidence.setCode &&
              canonicalNumber(card.collectorNumber) == evidence.number) {
            return await resolve(
              OcrReading(
                reading.text,
                reading.lines,
                photo: reading.photo,
                thumbnail: reading.thumbnail,
                quality: reading.quality,
                nameHint: candidates
                    .firstWhere((c) => c.oracleId == card.oracleId)
                    .englishName,
              ),
              deferVisualComparison: deferVisualComparison,
              stillCurrent: stillCurrent,
              profile: profile,
              library: library,
              catalog: catalog,
              visualCandidates: visualCandidates,
            );
          }
        } on ResolutionSuperseded {
          rethrow;
        } catch (_) {
          checkCurrent();
        }
      }
    }
    final printed = evidence.name == null
        ? null
        : printedNames?.lookup(evidence.name!);
    if (printed != null &&
        (((profile == ScanProfile.balanced || profile == ScanProfile.fast) &&
                (evidence.setCode == null ||
                    evidence.number == null ||
                    evidence.conflicting ||
                    evidence.numberCorrected)) ||
            canonicalName(printed.englishName) !=
                canonicalName(evidence.name!) ||
            canonicalName(originalName ?? '') !=
                canonicalName(evidence.name!))) {
      final translated = await _resolvePrintedIdentity(
        printed,
        evidence,
        checkCurrent,
        catalog: catalog,
        profile: profile,
      );
      if (translated != null) return translated;
      evidence = CardEvidence.fromReading(
        printedNames!.englishReading(reading),
        assumeEnglish: true,
      );
      local = library?.candidates(evidence) ?? <CardPrint>[];
    }
    if (profile == ScanProfile.balanced || profile == ScanProfile.fast)
      return _resolvePractical(evidence, local, checkCurrent, catalog: catalog);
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
