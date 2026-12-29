import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/domain/deck_categorizer.dart';
import 'package:mtg_vault/domain/multi_card_photo_service.dart';
import 'package:mtg_vault/features/decks/multi_card_review_list.dart';
import 'package:mtg_vault/features/decks/photo_list_scanner_screen.dart';
import 'package:mtg_vault/recognition/ocr_service.dart';
import 'package:mtg_vault/recognition/printed_name_index.dart';

Uint8List _makePngBytes({int width = 80, int height = 60}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(28, 36, 48));
  return Uint8List.fromList(img.encodePng(image));
}

PrintedNameIndex _buildSampleIndex() {
  return PrintedNameIndex.decode({
    'format': 2,
    'identities': [
      ['Sol Ring', '11111111-1111-1111-1111-111111111111'],
      ['Lightning Bolt', '22222222-2222-2222-2222-222222222222'],
      ['Arcane Signet', '33333333-3333-3333-3333-333333333333'],
      ["Atraxa, Praetors' Voice", '44444444-4444-4444-4444-444444444444'],
    ],
    'entries': [
      ['Sol Ring', 0],
      ['Anel Solar', 0],
      ['Lightning Bolt', 1],
      ['Arcane Signet', 2],
      ["Atraxa, Praetors' Voice", 3],
    ],
  });
}

class _FakeOcrService extends OcrService {
  _FakeOcrService(this.responseText);

  final String responseText;
  int calls = 0;

  @override
  Future<String> readFullImageText(Uint8List imageBytes) async {
    calls++;
    return responseText;
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MultiCardPhotoService', () {
    test('prepareImageForUpload redimensiona imagens >1800px e rejeita inválidas', () async {
      final largeBytes = _makePngBytes(width: 2400, height: 1200);
      final prepared = await MultiCardPhotoService.prepareImageForUpload(
        largeBytes,
      );
      final decoded = img.decodeJpg(prepared);
      expect(decoded, isNotNull);
      expect(decoded!.width, 1800);
      expect(decoded.height, 900);

      final smallBytes = _makePngBytes(width: 400, height: 300);
      final preparedSmall = await MultiCardPhotoService.prepareImageForUpload(
        smallBytes,
      );
      final decodedSmall = img.decodeJpg(preparedSmall);
      expect(decodedSmall, isNotNull);
      expect(decodedSmall!.width, 400);
      expect(decodedSmall.height, 300);

      await expectLater(
        () => MultiCardPhotoService.prepareImageForUpload(Uint8List(0)),
        throwsFormatException,
      );
      await expectLater(
        () => MultiCardPhotoService.prepareImageForUpload(
          Uint8List.fromList([1, 2, 3, 4]),
        ),
        throwsFormatException,
      );
    });

    test('scanImage normaliza OCR com PrintedNameIndex e agrupa duplicatas', () async {
      final index = _buildSampleIndex();
      late Map<String, dynamic> capturedRequest;
      final client = MockClient((request) async {
        expect(request.url.toString(), 'http://127.0.0.1:8090/ocr/multi-cards');
        expect(request.method, 'POST');
        capturedRequest = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'ok': true,
            'engine': 'opencv+tesseract',
            'detected_regions': 4,
            'cards': [
              {
                'name': 'Sol Ring',
                'raw_text': 'Sol Ring',
                'set_code': 'CMM',
                'collector_number': '0410',
                'quantity': 1,
                'confidence': 0.9,
              },
              {
                // Typo próximo que PrintedNameIndex repara para Sol Ring
                'name': 'Sol Rlng',
                'raw_text': 'Sol Rlng',
                'set_code': 'cmm',
                'collector_number': '410',
                'quantity': 1,
                'confidence': 0.85,
              },
              {
                // Alias PT-BR resolvido para o nome em inglês
                'name': 'Anel Solar',
                'raw_text': 'Anel Solar',
                'set_code': 'CMM',
                'collector_number': '410',
                'quantity': 1,
                'confidence': 0.88,
              },
              {
                // Typo em Lightning Bolt
                'name': 'Lighning Bolt',
                'raw_text': 'Lighning Bolt',
                'set_code': 'M11',
                'collector_number': '149',
                'quantity': 2,
                'confidence': 0.72,
              },
            ],
            'raw_text': 'Sol Ring\nSol Rlng\nAnel Solar\nLighning Bolt',
          }),
          200,
        );
      });

      final service = MultiCardPhotoService(
        serverUrl: 'http://127.0.0.1:8090/',
        client: client,
      );
      try {
        final result = await service.scanImage(
          _makePngBytes(width: 120, height: 90),
          index: index,
        );

        expect(capturedRequest['image_base64'], isA<String>());
        expect((capturedRequest['image_base64'] as String).isNotEmpty, isTrue);
        expect(result.engine, 'opencv+tesseract');
        expect(result.detectedRegions, 4);
        expect(result.candidates, hasLength(2));

        final first = result.candidates[0];
        expect(first.name, 'Sol Ring');
        expect(first.matchedCanonicalName, 'Sol Ring');
        expect(first.setCode, 'cmm');
        expect(first.collectorNumber, '410');
        expect(first.quantity, 3);
        expect(first.confidence, 0.9);

        final second = result.candidates[1];
        expect(second.name, 'Lightning Bolt');
        expect(second.matchedCanonicalName, 'Lightning Bolt');
        expect(second.setCode, 'm11');
        expect(second.collectorNumber, '149');
        expect(second.quantity, 2);

        final entries = result.toParsedDeckEntries();
        expect(entries, hasLength(2));
        expect(entries[0].quantity, 3);
        expect(entries[0].name, 'Sol Ring');
        expect(entries[0].setCode, 'cmm');
        expect(entries[0].collectorNumber, '410');
      } finally {
        service.dispose();
      }
    });

    test('scanImageWithFallback aciona OCR local quando servidor está offline', () async {
      final index = _buildSampleIndex();
      final client = MockClient(
        (_) async => http.Response(jsonEncode({'error': 'Indisponível'}), 503),
      );
      final service = MultiCardPhotoService(
        serverUrl: 'http://127.0.0.1:8090',
        client: client,
      );

      try {
        final fallbackResult = await service.scanImageWithFallback(
          _makePngBytes(),
          index: index,
          localOcrFallback: (_) async => '2x Sol Ring\nArcane Signet\nArcane Signet',
        );
        expect(fallbackResult.usedOfflineFallback, isTrue);
        expect(fallbackResult.engine, 'mlkit_offline');
        expect(fallbackResult.candidates, hasLength(2));
        expect(fallbackResult.candidates[0].name, 'Sol Ring');
        expect(fallbackResult.candidates[0].quantity, 2);
        expect(fallbackResult.candidates[1].name, 'Arcane Signet');
        expect(fallbackResult.candidates[1].quantity, 2);

        // Sem fallback local (Web), deve lançar MultiCardScanException legível
        await expectLater(
          () => service.scanImageWithFallback(_makePngBytes(), index: index),
          throwsA(
            isA<MultiCardScanException>().having(
              (e) => e.message,
              'message',
              contains('Indisponível'),
            ),
          ),
        );
      } finally {
        service.dispose();
      }
    });
  });

  group('MultiCardReviewList widget', () {
    testWidgets(
      'permite selecionar/desmarcar, ajustar quantidade, editar nome, adicionar carta e confirmar selecionadas',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final index = _buildSampleIndex();
        List<ParsedDeckEntry>? confirmed;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: MultiCardReviewList(
                initialCandidates: const [
                  MultiCardScanCandidate(
                    id: 'c1',
                    name: 'Sol Ring',
                    setCode: 'cmm',
                    collectorNumber: '410',
                    quantity: 1,
                    confidence: 0.9,
                    matchedCanonicalName: 'Sol Ring',
                  ),
                  MultiCardScanCandidate(
                    id: 'c2',
                    name: 'Lightning Bolt',
                    setCode: 'm11',
                    collectorNumber: '149',
                    quantity: 2,
                    confidence: 0.72,
                  ),
                ],
                engine: 'opencv+tesseract',
                detectedRegions: 3,
                printedNames: index,
                onConfirm: (entries) => confirmed = entries,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2 cartas detectadas'), findsOneWidget);
        expect(find.text('3 regiões'), findsOneWidget);
        expect(find.text('CMM #410'), findsOneWidget);
        expect(find.text('90%'), findsOneWidget);
        expect(find.text('Importar 3 cartas'), findsOneWidget);

        // Incrementa Sol Ring de 1 para 2
        await tester.tap(find.byTooltip('Aumentar quantidade').first);
        await tester.pumpAndSettle();
        expect(find.text('Importar 4 cartas'), findsOneWidget);

        // Desmarca todas e depois seleciona todas novamente
        await tester.tap(find.text('Desmarcar'));
        await tester.pumpAndSettle();
        expect(find.text('Importar 0 cartas'), findsOneWidget);
        expect(find.text('Selecionar todas'), findsOneWidget);

        await tester.tap(find.text('Selecionar todas'));
        await tester.pumpAndSettle();
        expect(find.text('Importar 4 cartas'), findsOneWidget);

        // Desmarca apenas Lightning Bolt (segunda linha)
        await tester.tap(find.byType(Checkbox).last);
        await tester.pumpAndSettle();
        expect(find.text('Importar 2 cartas'), findsOneWidget);

        // Edita Sol Ring -> Atraxa, Praetors' Voice
        await tester.tap(find.text('Sol Ring'));
        await tester.pumpAndSettle();
        expect(find.text('Editar carta'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da carta'),
          "Atraxa, Praetors' Voice",
        );
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
        expect(find.text("Atraxa, Praetors' Voice"), findsOneWidget);

        // Adiciona Arcane Signet manualmente
        await tester.tap(find.text('+ Adicionar carta'));
        await tester.pumpAndSettle();
        expect(find.text('Adicionar carta'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Nome da carta'),
          'Arcane Signet',
        );
        await tester.tap(find.text('Adicionar'));
        await tester.pumpAndSettle();
        expect(find.text('Arcane Signet'), findsOneWidget);
        expect(find.text('Importar 3 cartas'), findsOneWidget);

        // Confirma seleção
        await tester.tap(find.text('Importar 3 cartas'));
        await tester.pumpAndSettle();

        expect(confirmed, isNotNull);
        expect(confirmed, hasLength(2));
        expect(confirmed![0].name, "Atraxa, Praetors' Voice");
        expect(confirmed![0].quantity, 2);
        expect(confirmed![1].name, 'Arcane Signet');
        expect(confirmed![1].quantity, 1);
      },
    );
  });

  group('PhotoListScannerScreen IO', () {
    const channel = MethodChannel('br.com.henrique.mtg_vault/files');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    testWidgets(
      'seleciona foto da galeria via openImage, revisa cartas e retorna List<ParsedDeckEntry>',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pngBytes = _makePngBytes(width: 100, height: 80);
        final openedCalls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              openedCalls.add(call.method);
              if (call.method == 'openImage') {
                return pngBytes;
              }
              return null;
            });

        final service = MultiCardPhotoService(
          serverUrl: 'http://127.0.0.1:8090',
          client: MockClient((request) async {
            return http.Response(
              jsonEncode({
                'ok': true,
                'engine': 'opencv+tesseract',
                'detected_regions': 2,
                'cards': [
                  {
                    'name': 'Sol Ring',
                    'raw_text': 'Sol Ring',
                    'set_code': 'CMM',
                    'collector_number': '410',
                    'quantity': 1,
                    'confidence': 0.9,
                  },
                  {
                    'name': 'Command Tower',
                    'raw_text': 'Command Tower',
                    'set_code': 'CMM',
                    'collector_number': '420',
                    'quantity': 1,
                    'confidence': 0.85,
                  },
                ],
                'raw_text': 'Sol Ring\nCommand Tower',
              }),
              200,
            );
          }),
        );
        final fakeOcr = _FakeOcrService('');
        List<ParsedDeckEntry>? popped;

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        popped = await Navigator.push<List<ParsedDeckEntry>>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PhotoListScannerScreen(
                              photoService: service,
                              ocrService: fakeOcr,
                              printedNameIndex: _buildSampleIndex(),
                              skipCameraInit: true,
                            ),
                          ),
                        );
                      },
                      child: const Text('Abrir Scanner'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Abrir Scanner'));
          await tester.pumpAndSettle();

          expect(find.text('Capturar da câmera'), findsOneWidget);
          expect(find.text('Escolher da galeria'), findsOneWidget);

          await tester.tap(find.text('Escolher da galeria'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();

          expect(openedCalls, ['openImage']);
          expect(fakeOcr.calls, 0);
          expect(find.byType(MultiCardReviewList), findsOneWidget);
          expect(find.text('Sol Ring'), findsOneWidget);
          expect(find.text('Command Tower'), findsOneWidget);
          expect(find.text('Importar 2 cartas'), findsOneWidget);

          await tester.tap(find.text('Importar 2 cartas'));
          await tester.pumpAndSettle();

          expect(popped, isNotNull);
          expect(popped, hasLength(2));
          expect(popped![0].name, 'Sol Ring');
          expect(popped![0].setCode, 'cmm');
          expect(popped![1].name, 'Command Tower');
        } finally {
          service.dispose();
        }
      },
    );

    testWidgets(
      'usa fallback local OcrService quando servidor falha após seleção da galeria',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pngBytes = _makePngBytes(width: 90, height: 70);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'openImage') return pngBytes;
              return null;
            });

        final service = MultiCardPhotoService(
          serverUrl: 'http://127.0.0.1:8090',
          client: MockClient(
            (_) async => http.Response(jsonEncode({'error': 'Offline'}), 503),
          ),
        );
        final fakeOcr = _FakeOcrService('2x Sol Ring\n1 Lightning Bolt');
        List<ParsedDeckEntry>? popped;

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        popped = await Navigator.push<List<ParsedDeckEntry>>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PhotoListScannerScreen(
                              photoService: service,
                              ocrService: fakeOcr,
                              printedNameIndex: _buildSampleIndex(),
                              skipCameraInit: true,
                            ),
                          ),
                        );
                      },
                      child: const Text('Abrir Scanner'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Abrir Scanner'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Escolher da galeria'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();

          expect(fakeOcr.calls, 1);
          expect(find.textContaining('OCR offline no aparelho'), findsOneWidget);
          expect(find.text('Sol Ring'), findsOneWidget);
          expect(find.text('Lightning Bolt'), findsOneWidget);
          expect(find.text('Importar 3 cartas'), findsOneWidget);

          await tester.tap(find.text('Importar 3 cartas'));
          await tester.pumpAndSettle();

          expect(popped, isNotNull);
          expect(popped, hasLength(2));
          expect(popped![0].name, 'Sol Ring');
          expect(popped![0].quantity, 2);
          expect(popped![1].name, 'Lightning Bolt');
          expect(popped![1].quantity, 1);
        } finally {
          service.dispose();
        }
      },
    );

    testWidgets(
      'permite cancelar seleção da galeria e voltar para nova foto após revisão',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final pngBytes = _makePngBytes(width: 90, height: 70);
        var callCount = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'openImage') {
                callCount++;
                return callCount == 1 ? null : pngBytes;
              }
              return null;
            });

        final service = MultiCardPhotoService(
          serverUrl: 'http://127.0.0.1:8090',
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'ok': true,
                'engine': 'opencv+tesseract',
                'detected_regions': 1,
                'cards': [
                  {'name': 'Sol Ring', 'quantity': 1, 'confidence': 0.9},
                ],
                'raw_text': 'Sol Ring',
              }),
              200,
            ),
          ),
        );

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: PhotoListScannerScreen(
                photoService: service,
                ocrService: _FakeOcrService(''),
                printedNameIndex: _buildSampleIndex(),
                skipCameraInit: true,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Primeira chamada retorna null (usuário cancelou) -> permanece na tela de captura
          await tester.tap(find.text('Escolher da galeria'));
          await tester.pumpAndSettle();
          expect(find.byType(MultiCardReviewList), findsNothing);
          expect(find.text('Escolher da galeria'), findsOneWidget);

          // Segunda chamada seleciona imagem -> vai para revisão -> "Nova foto" volta para captura
          await tester.tap(find.text('Escolher da galeria'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          expect(find.byType(MultiCardReviewList), findsOneWidget);

          await tester.tap(find.text('Nova foto').first);
          await tester.pumpAndSettle();
          expect(find.byType(MultiCardReviewList), findsNothing);
          expect(find.text('Escolher da galeria'), findsOneWidget);
        } finally {
          service.dispose();
        }
      },
    );
  });
}
