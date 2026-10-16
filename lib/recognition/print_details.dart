import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Reference comparison for a human reviewer, NOT a trained set classifier.
/// Geometry assumes a straight upright card; unsupported/misaligned frames
/// remain suggestions. Identity and exact footer evidence are independent.
List<List<int>> printDetails(Uint8List bytes) {
  img.Image? source;
  try {
    source = img.decodeImage(bytes);
  } catch (_) {
    return [];
  }
  if (source == null || source.width < 80 || source.height < 100) return [];
  List<int> region(
    double left,
    double top,
    double width,
    double height,
    int columns,
    int rows,
  ) {
    final crop = img.copyCrop(
      source!,
      x: (source.width * left).floor(),
      y: (source.height * top).floor(),
      width: (source.width * width).floor(),
      height: (source.height * height).floor(),
    );
    final small = img.copyResize(
      crop,
      width: columns,
      height: rows,
      interpolation: img.Interpolation.average,
    );
    final values = [for (final p in small) p.luminance.toDouble()];
    final mean = values.reduce((a, b) => a + b) / values.length;
    final std = math.max(
      16.0,
      math.sqrt(
        values.fold<double>(0, (s, v) => s + (v - mean) * (v - mean)) /
            values.length,
      ),
    );
    return values
        .map((v) => (128 + (v - mean) / std * 32).round().clamp(0, 255))
        .toList();
  }

  return [
    region(.10, .16, .80, .37, 24, 12), // art family first
    [
      ...region(.01, .04, .08, .91, 3, 24),
      ...region(.91, .04, .08, .91, 3, 24),
      ...region(.08, .86, .84, .13, 24, 4),
    ], // frame + footer
    region(.77, .51, .21, .16, 16, 12), // usual type-line/set-symbol area
  ];
}

double detailDistance(List<int> a, List<int> b) {
  if (a.isEmpty || a.length != b.length) return 1;
  var sum = 0;
  for (var i = 0; i < a.length; i++) sum += (a[i] - b[i]).abs();
  return sum / (a.length * 255);
}

/// Groups by near art before comparing frame/symbol. Scores are distances,
/// never a probability of printing correctness and never an auto-select signal.
List<Map<String, Object>> rankPrintDetails(Map<String, Object> input) {
  final query = printDetails(input['photo'] as Uint8List);
  if (query.isEmpty) return [];
  final rows = <Map<String, Object>>[];
  for (final row in (input['references'] as List).cast<Map>()) {
    final ref = printDetails(row['bytes'] as Uint8List);
    if (ref.isEmpty) continue;
    final art = detailDistance(query[0], ref[0]);
    final frame = detailDistance(query[1], ref[1]);
    final symbol = detailDistance(query[2], ref[2]);
    rows.add({
      'id': row['id'] as String,
      'art': art,
      'frame': frame,
      'symbol': symbol,
      'score': .45 * frame + .55 * symbol,
    });
  }
  if (rows.isEmpty) return [];
  final bestArt = rows.map((r) => r['art'] as double).reduce(math.min);
  rows.sort((a, b) {
    final aFamily = (a['art'] as double) <= bestArt + .025;
    final bFamily = (b['art'] as double) <= bestArt + .025;
    if (aFamily != bFamily) return aFamily ? -1 : 1;
    return (a['score'] as double).compareTo(b['score'] as double);
  });
  return rows;
}
