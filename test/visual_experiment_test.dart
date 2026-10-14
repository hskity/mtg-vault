import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/domain/card_print.dart';
import 'package:mtg_vault/data/edition_library.dart';
import 'package:mtg_vault/recognition/visual_experiment.dart';
import 'package:mtg_vault/recognition/visual_comparison.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'recognition_test.dart' show FakeApi, fixture, reading;
import 'edition_library_test.dart' show MemoryCache;

void main() {
  test(
    'Detecta quatro cantos de quadrilátero inclinado e retifica com projeção',
    () {
      final image = img.Image(width: 240, height: 340);
      img.fill(image, color: img.ColorRgb8(10, 10, 10));
      img.fillPolygon(
        image,
        vertices: [
          img.Point(35, 35),
          img.Point(200, 52),
          img.Point(210, 300),
          img.Point(20, 275),
        ],
        color: img.ColorRgb8(230, 230, 230),
      );
      final corners = detectCardCorners(image);
      expect(corners, hasLength(8));
      expect(corners![0], closeTo(35, 6));
      expect(corners[1], closeTo(35, 6));
      final output = rectifyCard({
        'bytes': Uint8List.fromList(img.encodeJpg(image)),
        'corners': corners,
      });
      expect(output, isNotNull);
      final rectified = img.decodeImage(output!)!;
      expect(rectified.width, 252);
      expect(rectified.height, 352);
      expect(rectified.getPixel(126, 176).r, greaterThan(200));
    },
  );
  test(
    'Baixo contraste/reflexo sem contorno confiável não força geometria',
    () {
      final image = img.Image(width: 240, height: 340);
      img.fill(image, color: img.ColorRgb8(180, 180, 180));
      expect(detectCardCorners(image), isNull);
      expect(
        rectifyCard({'bytes': Uint8List.fromList(img.encodeJpg(image))}),
        isNull,
      );
      expect(
        rectifyCard({
          'bytes': Uint8List.fromList([1, 2, 3]),
        }),
        isNull,
      );
    },
  );
  test(
    'Mesma arte mantém prints diferentes; assinatura só seleciona candidatos',
    () {
      final image = img.Image(width: 252, height: 352);
      img.fill(image, color: img.ColorRgb8(130, 90, 60));
      final photo = Uint8List.fromList(img.encodeJpg(image));
      final sig = artSignature(photo);
      final ids = rankVisual({
        'bytes': photo,
        'references': {'normal': sig, 'alternative': sig, 'reprint': sig},
      });
      expect(ids.toSet(), {'normal', 'alternative', 'reprint'});
    },
  );
  test('Evidência OCR contraditória vence referência visual', () async {
    final api = FakeApi();
    final result = await PrintResolver(api).resolve(
      reading('C 149 M11 EN'),
      visualCandidates: [fixture('visual-wrong', 'dsk')],
    );
    expect(result.candidates.any((c) => c.card.id == 'visual-wrong'), false);
    api.close();
  });
  test(
    'Piloto expira e cobre somente edições selecionadas; nenhum download automático',
    () async {
      final cache = MemoryCache();
      final library = EditionLibrary(cache);
      await library.select({'m11'});
      await library.save('m11', [fixture('normal', 'm11')]);
      final body = jsonEncode({
        'format': 1,
        'items': [
          {
            'card': fixture('normal', 'm11').raw,
            'signature': List.filled(288, 100),
          },
          {
            'card': fixture('outside', 'dsk').raw,
            'signature': List.filled(288, 100),
          },
        ],
      });
      cache.entries['mtg-local:visual:pilot'] = CacheEntry(
        body,
        DateTime.now().add(const Duration(days: 1)),
      );
      final experiment = VisualExperiment(cache);
      await experiment.load(library);
      expect(experiment.cards.keys, ['normal']);
      cache.entries['mtg-local:visual:pilot'] = CacheEntry(
        body,
        DateTime.now().subtract(const Duration(days: 1)),
      );
      await experiment.load(library);
      expect(experiment.ready, false);
    },
  );
  test('Preparação visual cancelada não substitui o índice anterior', () async {
    final folder = await Directory.systemTemp.createTemp('mtg_visual_cancel_');
    final cache = MemoryCache(), library = EditionLibrary(MemoryCache());
    final cards = [
      for (final id in ['a', 'b'])
        CardPrint({
          ...fixture(id, 'm11').raw,
          'image_uris': {'small': 'https://cards.scryfall.io/small/$id.jpg'},
        }),
    ];
    await library.select({'m11'});
    await library.save('m11', cards);
    final photo = img.Image(width: 180, height: 252);
    img.fill(photo, color: img.ColorRgb8(130, 90, 60));
    final image = File('${folder.path}/image.jpg');
    await image.writeAsBytes(img.encodeJpg(photo));
    final previous = CacheEntry(
      '{"format":1,"items":[]}',
      DateTime.now().add(const Duration(days: 1)),
    );
    cache.entries['mtg-local:visual:pilot'] = previous;
    final experiment = VisualExperiment(cache, imageLoader: (_) async => image);
    var current = true;
    await expectLater(
      experiment.prepare(
        library,
        current: () => current,
        progress: (n, total, bytes) {
          current = false;
        },
      ),
      throwsStateError,
    );
    expect(cache.entries['mtg-local:visual:pilot'], same(previous));
    expect(experiment.ready, false);
    await folder.delete(recursive: true);
  });
}
