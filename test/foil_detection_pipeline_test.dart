import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/domain/collection_card.dart';
import 'package:mtg_vault/features/cards/confirmation_screen.dart';
import 'package:mtg_vault/recognition/evidence.dart';
import 'package:mtg_vault/recognition/foil_detector.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';

class _RecordingStore implements CollectionStore {
  CollectionCard? saved;

  @override
  Future<CollectionCard> add(CollectionCard card) async {
    saved = card;
    return card;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CardPrint _cardWithFinishes(List<String> finishes) => CardPrint({
  'id': 'foil-test-print',
  'name': 'Lightning Bolt',
  'set': 'mh3',
  'set_name': 'Modern Horizons 3',
  'collector_number': '254',
  'lang': 'en',
  'games': ['paper'],
  'finishes': finishes,
});

OcrReading _footerReading(List<OcrLine> lines) =>
    OcrReading(lines.map((l) => l.text).join('\n'), lines);

int _hsvToPackedRgb(double hDeg, double s, double v) {
  final c = v * s;
  final x = c * (1 - ((hDeg / 60.0) % 2 - 1).abs());
  final m = v - c;
  final double rp, gp, bp;
  if (hDeg < 60) {
    rp = c;
    gp = x;
    bp = 0;
  } else if (hDeg < 120) {
    rp = x;
    gp = c;
    bp = 0;
  } else if (hDeg < 180) {
    rp = 0;
    gp = c;
    bp = x;
  } else if (hDeg < 240) {
    rp = 0;
    gp = x;
    bp = c;
  } else if (hDeg < 300) {
    rp = x;
    gp = 0;
    bp = c;
  } else {
    rp = c;
    gp = 0;
    bp = x;
  }
  final r = ((rp + m) * 255).round().clamp(0, 255);
  final g = ((gp + m) * 255).round().clamp(0, 255);
  final b = ((bp + m) * 255).round().clamp(0, 255);
  return (r << 16) | (g << 8) | b;
}

void main() {
  group('Camada 1 — CardEvidence.footerIndicatesFoil', () {
    test('detecta separadores foil (★, *, ✦) com setCode e idioma', () {
      for (final sample in [
        ('MH3 ★ EN', 'mh3', 'en'),
        ('MH3★EN', 'mh3', 'en'),
        ('CMM * PT', 'cmm', 'pt'),
        ('FDN ✦ ES', 'fdn', 'es'),
      ]) {
        final reading = _footerReading([
          const OcrLine('Lightning Bolt', .05, .05),
          OcrLine(sample.$1, .92, .05),
        ]);
        final ev = CardEvidence.fromReading(reading, assumeEnglish: false);
        expect(ev.setCode, sample.$2, reason: sample.$1);
        expect(ev.language, sample.$3, reason: sample.$1);
        expect(ev.footerIndicatesFoil, isTrue, reason: sample.$1);
      }

      final multiline = CardEvidence.fromReading(
        _footerReading([
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('149', .86, .05),
          const OcrLine('MH3 ★ EN', .92, .05),
        ]),
        assumeEnglish: true,
      );
      expect(multiline.setCode, 'mh3');
      expect(multiline.number, '149');
      expect(multiline.footerIndicatesFoil, isTrue);

      final modernPrefix = CardEvidence.fromReading(
        _footerReading([
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('M 0254 MH3 ★ EN', .92, .05),
        ]),
        assumeEnglish: true,
      );
      expect(modernPrefix.setCode, 'mh3');
      expect(modernPrefix.number, '254');
      expect(modernPrefix.footerIndicatesFoil, isTrue);
    });

    test('detecta separadores non-foil (•, ·) com setCode e idioma', () {
      for (final sample in [
        ('MH3 • EN', 'mh3', 'en'),
        ('FDN · PT', 'fdn', 'pt'),
        ('DSK•EN', 'dsk', 'en'),
      ]) {
        final reading = _footerReading([
          const OcrLine('Lightning Bolt', .05, .05),
          OcrLine(sample.$1, .92, .05),
        ]);
        final ev = CardEvidence.fromReading(reading, assumeEnglish: false);
        expect(ev.setCode, sample.$2, reason: sample.$1);
        expect(ev.language, sample.$3, reason: sample.$1);
        expect(ev.footerIndicatesFoil, isFalse, reason: sample.$1);
      }
    });

    test('preserva sufixo ★ no número sem confundir com rodapé foil', () {
      final ev = CardEvidence.fromReading(
        _footerReading([
          const OcrLine('Lightning Bolt', .05, .05),
          const OcrLine('C 149★ M11 DE PT', .92, .05),
        ]),
        assumeEnglish: true,
      );
      expect(ev.setCode, 'm11');
      expect(ev.number, '149★');
      expect(ev.language, 'en');
      expect(ev.footerIndicatesFoil, isNull);
    });
  });

  group('Camada 2 — Trava Scryfall finishes + hierarquia de decisão', () {
    test('trava em nonfoil quando edição não possui foil nem etched', () {
      final res = resolveCardFinish(
        availableFinishes: const ['nonfoil'],
        footerIndicatesFoil: true,
        opticalSpecularityScore: 0.95,
      );
      expect(res.finish, CardFinish.nonfoil);
      expect(res.lockedByScryfall, isTrue);
      expect(res.source, 'scryfall_lock');
    });

    test('trava em foil ou etched quando edição é exclusiva', () {
      final foilOnly = resolveCardFinish(
        availableFinishes: const ['foil'],
        footerIndicatesFoil: null,
        opticalSpecularityScore: 0.0,
      );
      expect(foilOnly.finish, CardFinish.foil);
      expect(foilOnly.lockedByScryfall, isTrue);
      expect(foilOnly.source, 'scryfall_lock');

      final etchedOnly = resolveCardFinish(
        availableFinishes: const ['etched'],
        footerIndicatesFoil: null,
        opticalSpecularityScore: 0.0,
      );
      expect(etchedOnly.finish, CardFinish.etched);
      expect(etchedOnly.lockedByScryfall, isTrue);
      expect(etchedOnly.source, 'scryfall_lock');
    });

    test('prioriza rodapé (★/•) e recorre à óptica HSV quando ausente', () {
      const hybrid = ['nonfoil', 'foil', 'etched'];

      final byStar = resolveCardFinish(
        availableFinishes: hybrid,
        footerIndicatesFoil: true,
        opticalSpecularityScore: 0.10,
      );
      expect(byStar.finish, CardFinish.foil);
      expect(byStar.lockedByScryfall, isFalse);
      expect(byStar.source, 'footer_star');

      final byDot = resolveCardFinish(
        availableFinishes: hybrid,
        footerIndicatesFoil: false,
        opticalSpecularityScore: 0.80,
      );
      expect(byDot.finish, CardFinish.nonfoil);
      expect(byDot.lockedByScryfall, isFalse);
      expect(byDot.source, 'footer_dot');

      final byOpticsHigh = resolveCardFinish(
        availableFinishes: hybrid,
        footerIndicatesFoil: null,
        opticalSpecularityScore: 0.72,
      );
      expect(byOpticsHigh.finish, CardFinish.foil);
      expect(byOpticsHigh.source, 'optical_hsv');

      final byOpticsLow = resolveCardFinish(
        availableFinishes: hybrid,
        footerIndicatesFoil: null,
        opticalSpecularityScore: 0.20,
      );
      expect(byOpticsLow.finish, CardFinish.nonfoil);
      expect(byOpticsLow.source, 'default_nonfoil');
    });
  });

  group('Camada 3 — MultiFrameFoilTracker e ArtBoxHsvFrame', () {
    test('retorna null com menos de 3 frames', () {
      final tracker = MultiFrameFoilTracker();
      final frame = ArtBoxHsvFrame.fromRgbPixels(
        width: 100,
        height: 140,
        rgbAt: (_, _) => 0x808080,
      );
      expect(tracker.computeSpecularityScore(), isNull);
      tracker.addFrame(frame);
      expect(tracker.frameCount, 1);
      expect(tracker.computeSpecularityScore(), isNull);
      tracker.addFrame(frame);
      expect(tracker.frameCount, 2);
      expect(tracker.computeSpecularityScore(), isNull);
    });

    test('evita falso positivo em arte colorida estática non-foil', () {
      final tracker = MultiFrameFoilTracker();
      for (var t = 0; t < 4; t++) {
        final vScale = 0.88 + t * 0.02;
        tracker.addFrame(
          ArtBoxHsvFrame.fromRgbPixels(
            width: 100,
            height: 140,
            rgbAt: (x, y) {
              final hue = ((x * 3 + y * 2) % 360).toDouble();
              return _hsvToPackedRgb(hue, 0.65, math.min(0.95, vScale));
            },
          ),
        );
      }
      final score = tracker.computeSpecularityScore()!;
      expect(score, lessThan(0.25));
      expect(
        resolveCardFinish(
          availableFinishes: const ['nonfoil', 'foil'],
          opticalSpecularityScore: score,
        ).finish,
        CardFinish.nonfoil,
      );
    });

    test('evita falso positivo em reflexo branco móvel de sleeve', () {
      final tracker = MultiFrameFoilTracker();
      for (var t = 0; t < 4; t++) {
        final bandStart = 20 + t * 14;
        tracker.addFrame(
          ArtBoxHsvFrame.fromRgbPixels(
            width: 100,
            height: 140,
            rgbAt: (x, y) {
              // Faixa de reflexo branco puro (R=250, G=250, B=250) movendo-se pela caixa de arte.
              if (x >= bandStart && x < bandStart + 18) {
                return 0xFAFAFA;
              }
              return _hsvToPackedRgb(25.0, 0.60, 0.55);
            },
          ),
        );
      }
      final score = tracker.computeSpecularityScore()!;
      expect(score, lessThan(0.55));
      expect(
        resolveCardFinish(
          availableFinishes: const ['nonfoil', 'foil'],
          opticalSpecularityScore: score,
        ).finish,
        CardFinish.nonfoil,
      );
    });

    test('detecta brilho especular arco-íris multi-frame de carta foil real', () {
      final tracker = MultiFrameFoilTracker();
      const rainbowHues = [30.0, 95.0, 170.0, 270.0];
      for (var t = 0; t < 4; t++) {
        final hue = rainbowHues[t];
        tracker.addFrame(
          ArtBoxHsvFrame.fromRgbPixels(
            width: 100,
            height: 140,
            rgbAt: (x, y) {
              // Região central da caixa de arte exibindo brilho foil saturado que gira de matiz.
              if (x >= 30 && x <= 70 && y >= 35 && y <= 65) {
                return _hsvToPackedRgb(hue, 0.55, 0.94);
              }
              return _hsvToPackedRgb(210.0, 0.35, 0.45);
            },
          ),
        );
      }
      final score = tracker.computeSpecularityScore()!;
      expect(score, greaterThanOrEqualTo(0.55));
      expect(
        resolveCardFinish(
          availableFinishes: const ['nonfoil', 'foil'],
          opticalSpecularityScore: score,
        ).finish,
        CardFinish.foil,
      );
    });

    test('ArtBoxHsvFrame.fromYuv420 extrai frame com rotação 90° e trata buffer truncado', () {
      const imageWidth = 160;
      const imageHeight = 120;
      final yBytes = Uint8List(imageWidth * imageHeight)..fillRange(0, imageWidth * imageHeight, 200);
      final uvSize = (imageWidth ~/ 2) * (imageHeight ~/ 2);
      final uBytes = Uint8List(uvSize)..fillRange(0, uvSize, 128);
      final vBytes = Uint8List(uvSize)..fillRange(0, uvSize, 190);

      final valid = ArtBoxHsvFrame.fromYuv420(
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        rotation: 90,
        viewport: const Size(360, 480),
        guide: const Rect.fromLTWH(40, 40, 280, 390),
        yBytes: yBytes,
        yRowStride: imageWidth,
        yPixelStride: 1,
        uBytes: uBytes,
        uRowStride: imageWidth ~/ 2,
        uPixelStride: 1,
        vBytes: vBytes,
        vRowStride: imageWidth ~/ 2,
        vPixelStride: 1,
      );
      expect(valid, isNotNull);
      expect(valid!.val.length, ArtBoxHsvFrame.cellCount);
      expect(valid.val.first, greaterThan(0.7));

      final truncated = ArtBoxHsvFrame.fromYuv420(
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        rotation: 90,
        viewport: const Size(360, 480),
        guide: const Rect.fromLTWH(40, 40, 280, 390),
        yBytes: Uint8List(10),
        yRowStride: imageWidth,
        yPixelStride: 1,
        uBytes: uBytes,
        uRowStride: imageWidth ~/ 2,
        uPixelStride: 1,
        vBytes: vBytes,
        vRowStride: imageWidth ~/ 2,
        vPixelStride: 1,
      );
      expect(truncated, isNull);
    });
  });

  group('Camada 4 — ConfirmationScreen toggle rápido de 1 toque', () {
    testWidgets('abre em Foil e permite trocar para Etched ou Normal em 1 toque', (
      tester,
    ) async {
      final store = _RecordingStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ConfirmationScreen(
            card: _cardWithFinishes(const ['nonfoil', 'foil', 'etched']),
            store: store,
            initialFinish: CardFinish.foil,
          ),
        ),
      );
      final toggle = find.byKey(const ValueKey('confirmation-finish-toggle'));
      await tester.scrollUntilVisible(
        toggle,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      expect(
        tester.widget<SegmentedButton<CardFinish>>(toggle).selected,
        {CardFinish.foil},
      );

      await tester.tap(find.descendant(of: toggle, matching: find.text('Etched')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SegmentedButton<CardFinish>>(toggle).selected,
        {CardFinish.etched},
      );

      await tester.tap(find.descendant(of: toggle, matching: find.text('Normal')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SegmentedButton<CardFinish>>(toggle).selected,
        {CardFinish.nonfoil},
      );

      final save = find.text('Adicionar à coleção');
      await tester.scrollUntilVisible(
        save,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.saved?.finish, CardFinish.nonfoil);
    });

    testWidgets('carta foil-only abre travada em Foil e salva em 1 toque', (
      tester,
    ) async {
      final store = _RecordingStore();
      final resolution = resolveCardFinish(availableFinishes: const ['foil']);
      await tester.pumpWidget(
        MaterialApp(
          home: ConfirmationScreen(
            card: _cardWithFinishes(const ['foil']),
            store: store,
            initialFinish: resolution.finish,
          ),
        ),
      );
      final toggle = find.byKey(const ValueKey('confirmation-finish-toggle'));
      await tester.scrollUntilVisible(
        toggle,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final segmented = tester.widget<SegmentedButton<CardFinish>>(toggle);
      expect(segmented.selected, {CardFinish.foil});
      expect(
        segmented.segments.firstWhere((s) => s.value == CardFinish.nonfoil).enabled,
        isFalse,
      );
      expect(
        segmented.segments.firstWhere((s) => s.value == CardFinish.etched).enabled,
        isFalse,
      );

      final save = find.text('Adicionar à coleção');
      await tester.scrollUntilVisible(
        save,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.saved?.finish, CardFinish.foil);
    });
  });
}
