import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import '../data/api_cache.dart';
import '../data/edition_library.dart';
import '../data/official_images.dart';
import '../domain/card_print.dart';
import 'visual_comparison.dart';

/// Conservative contrast detector. A rejected contour leaves the OCR path intact.
List<double>? detectCardCorners(img.Image source) {
  final image = img.copyResize(source, width: math.min(256, source.width));
  final w = image.width, h = image.height;
  if (w < 32 || h < 32) return null;
  double luma(int x, int y) {
    final p = image.getPixel(x, y);
    return .299 * p.r + .587 * p.g + .114 * p.b;
  }

  final borders = <double>[];
  for (var i = 0; i < 12; i++) {
    final x = (i * (w - 1) / 11).round(), y = (i * (h - 1) / 11).round();
    borders.addAll([luma(x, 0), luma(x, h - 1), luma(0, y), luma(w - 1, y)]);
  }
  borders.sort();
  final background = borders[borders.length ~/ 2];
  final mask = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if ((luma(x, y) - background).abs() > 35) mask[y * w + x] = 1;
    }
  }
  var best = <int>[];
  for (var start = 0; start < mask.length; start++) {
    if (mask[start] != 1) continue;
    final component = <int>[start];
    mask[start] = 2;
    for (var j = 0; j < component.length; j++) {
      final i = component[j], x = i % w, y = i ~/ w;
      for (final n in [
        if (x > 0) i - 1,
        if (x < w - 1) i + 1,
        if (y > 0) i - w,
        if (y < h - 1) i + w,
      ]) {
        if (mask[n] == 1) {
          mask[n] = 2;
          component.add(n);
        }
      }
    }
    if (component.length > best.length) best = component;
  }
  if (best.length < w * h * .2 || best.length > w * h * .95) return null;
  int extreme(int Function(int) score, bool smallest) => best.reduce(
    (a, b) => (smallest ? score(a) < score(b) : score(a) > score(b)) ? a : b,
  );
  final tl = extreme((i) => i % w + i ~/ w, true),
      br = extreme((i) => i % w + i ~/ w, false);
  final tr = extreme((i) => i % w - i ~/ w, false),
      bl = extreme((i) => i % w - i ~/ w, true);
  final corners = [tl, tr, br, bl];
  if (corners.toSet().length != 4) return null;
  double cross(int a, int b, int c) =>
      ((b % w - a % w) * (c ~/ w - b ~/ w) -
              (b ~/ w - a ~/ w) * (c % w - b % w))
          .toDouble();
  if (List.generate(
    4,
    (i) => cross(corners[i], corners[(i + 1) % 4], corners[(i + 2) % 4]),
  ).any((v) => v <= 0))
    return null;
  double distance(int a, int b) =>
      math.sqrt(math.pow(a % w - b % w, 2) + math.pow(a ~/ w - b ~/ w, 2));
  final ratio =
      (distance(tl, tr) + distance(bl, br)) /
      (distance(tl, bl) + distance(tr, br));
  if (ratio < .4 || ratio > 1.05) return null;
  return [
    for (final i in corners) ...[
      (i % w) * (source.width - 1) / (w - 1),
      (i ~/ w) * (source.height - 1) / (h - 1),
    ],
  ];
}

/// Projective map from a unit rectangle to TL,TR,BR,BL, not a simple bounding crop.
Uint8List? rectifyCard(Map<String, Object> request) {
  final bytes = request['bytes'] as Uint8List;
  if (bytes.length < 16) return null;
  img.Image? source;
  try {
    source = img.decodeImage(bytes);
  } on RangeError {
    return null;
  }
  if (source == null) return null;
  final q =
      (request['corners'] as List?)?.cast<double>() ??
      detectCardCorners(source);
  if (q == null || q.length != 8 || q.any((v) => !v.isFinite)) return null;
  final x0 = q[0],
      y0 = q[1],
      x1 = q[2],
      y1 = q[3],
      x2 = q[4],
      y2 = q[5],
      x3 = q[6],
      y3 = q[7];
  final dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3;
  final det = dx1 * dy2 - dx2 * dy1;
  if (det.abs() < 1e-8) return null;
  final g = (dx3 * dy2 - dx2 * dy3) / det, h = (dx1 * dy3 - dx3 * dy1) / det;
  final a = x1 - x0 + g * x1,
      b = x3 - x0 + h * x3,
      d = y1 - y0 + g * y1,
      e = y3 - y0 + h * y3;
  final out = img.Image(width: 252, height: 352);
  for (var y = 0; y < out.height; y++) {
    for (var x = 0; x < out.width; x++) {
      final u = x / (out.width - 1),
          v = y / (out.height - 1),
          z = g * u + h * v + 1;
      if (z.abs() < 1e-8) return null;
      final sx = ((a * u + b * v + x0) / z).round().clamp(0, source.width - 1);
      final sy = ((d * u + e * v + y0) / z).round().clamp(0, source.height - 1);
      out.setPixel(x, y, source.getPixel(sx, sy));
    }
  }
  return Uint8List.fromList(img.encodeJpg(out, quality: 85));
}

List<String> rankVisual(Map<String, Object> input) {
  final signature = artSignature(input['bytes'] as Uint8List);
  final references = (input['references'] as Map).cast<String, List<int>>();
  final scored =
      references.entries
          .map((e) => MapEntry(e.key, signatureSimilarity(signature, e.value)))
          .toList()
        ..sort((a, b) => b.value.compareTo(a.value));
  return scored.where((e) => e.value > .65).take(8).map((e) => e.key).toList();
}

class VisualExperiment {
  VisualExperiment(this.cache, {Future<File?> Function(String)? imageLoader})
    : _images = imageLoader ?? OfficialImages.load;
  final Future<File?> Function(String) _images;
  final ApiCache cache;
  final signatures = <String, List<int>>{};
  final cards = <String, CardPrint>{};
  static const maxReferences = 200;
  bool get ready => signatures.isNotEmpty;
  Future<void> load(EditionLibrary library) async {
    signatures.clear();
    cards.clear();
    final entry = await cache.readCache('mtg-local:visual:pilot');
    if (entry == null || entry.expiresAt.isBefore(DateTime.now())) return;
    final data = jsonDecode(entry.body) as Map<String, dynamic>;
    if (data['format'] != 1) return;
    for (final item in (data['items'] as List).take(maxReferences)) {
      final c = CardPrint(Map<String, dynamic>.from(item['card'] as Map));
      if (!library.selected.contains(c.setCode) ||
          library.snapshots[c.setCode]?.stale != false)
        continue;
      cards[c.id] = c;
      signatures[c.id] = (item['signature'] as List).cast<int>();
    }
  }

  Future<void> prepare(
    EditionLibrary library, {
    required bool Function() current,
    required void Function(int, int, int) progress,
  }) async {
    final editions = library.selected.take(3).toList();
    final perEdition = [
      for (final code in editions)
        List<CardPrint>.of(library.snapshots[code]?.cards ?? <CardPrint>[]),
    ];
    final options = <CardPrint>[];
    // Round-robin preserves coverage of each edition instead of filling the pilot with the first set.
    for (var i = 0; options.length < maxReferences; i++) {
      var added = false;
      for (final group in perEdition) {
        if (i < group.length && options.length < maxReferences) {
          options.add(group[i]);
          added = true;
        }
      }
      if (!added) break;
    }
    if (options.isEmpty)
      throw StateError('Baixe os dados de até três edições primeiro.');
    final nextCards = <String, CardPrint>{},
        nextSignatures = <String, List<int>>{};
    var bytes = 0, count = 0;
    for (final c in options) {
      if (!current()) throw StateError('Preparação cancelada.');
      final uri = c.thumbnailUri;
      if (uri != null) {
        final file = await _images(uri);
        if (!current()) throw StateError('Preparação cancelada.');
        if (file != null) {
          final photo = await file.readAsBytes();
          bytes += photo.length;
          if (bytes > 20 * 1024 * 1024)
            throw StateError('Referências excedem o orçamento de 20 MB.');
          final sig = await compute(artSignature, photo);
          if (sig.isNotEmpty) {
            nextCards[c.id] = c;
            nextSignatures[c.id] = sig;
          }
        }
      }
      progress(++count, options.length, bytes);
    }
    if (!current()) throw StateError('Preparação cancelada.');
    final body = jsonEncode({
      'format': 1,
      'items': [
        for (final id in nextCards.keys)
          {'card': nextCards[id]!.raw, 'signature': nextSignatures[id]},
      ],
    });
    await cache.writeCache(
      'mtg-local:visual:pilot',
      CacheEntry(body, DateTime.now().add(const Duration(days: 7))),
    );
    cards
      ..clear()
      ..addAll(nextCards);
    signatures
      ..clear()
      ..addAll(nextSignatures);
  }

  Future<List<CardPrint>> shortlist(Uint8List photo) async {
    final timer = Stopwatch()..start();
    final rectified = await compute(rectifyCard, {'bytes': photo});
    final ids = await compute(rankVisual, {
      'bytes': rectified ?? photo,
      'references': signatures,
    });
    debugPrint(
      'MTG_VISUAL rectify=${rectified != null} references=${signatures.length} shortlist=${ids.length} total=${timer.elapsedMilliseconds}ms',
    );
    return ids.map((id) => cards[id]!).toList();
  }
}
