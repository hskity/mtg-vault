import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/official_images.dart';

class PlatformCardPicture extends StatelessWidget {
  const PlatformCardPicture({
    super.key,
    required this.uri,
    required this.width,
  });

  final String? uri;
  final double width;

  @override
  Widget build(BuildContext context) {
    final raw = uri;
    if (raw == null || raw.trim().isEmpty) {
      return _placeholder();
    }
    final effective = width <= 180 ? OfficialImages.thumbnail(raw) : raw;
    return Image.network(
      effective,
      fit: BoxFit.contain,
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return const ColoredBox(
          color: AppTheme.surface,
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
      errorBuilder: (_, __, ___) => _placeholder(),
    );
  }

  Widget _placeholder() => const ColoredBox(
    color: AppTheme.surface,
    child: Center(child: Icon(Icons.style_outlined)),
  );
}
