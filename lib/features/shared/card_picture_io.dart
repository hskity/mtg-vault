import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/official_images.dart';

class PlatformCardPicture extends StatefulWidget {
  const PlatformCardPicture({
    super.key,
    required this.uri,
    required this.width,
  });

  final String? uri;
  final double width;

  @override
  State<PlatformCardPicture> createState() => _PlatformCardPictureState();
}

class _PlatformCardPictureState extends State<PlatformCardPicture> {
  Future<File?>? _file;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PlatformCardPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri || oldWidget.width != widget.width) {
      _load();
    }
  }

  void _load() {
    _file = widget.uri == null
        ? null
        : OfficialImages.load(
            widget.width <= 180
                ? OfficialImages.thumbnail(widget.uri!)
                : widget.uri!,
          );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _file,
      builder: (_, snapshot) =>
          snapshot.connectionState == ConnectionState.waiting
          ? const ColoredBox(
              color: AppTheme.surface,
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          : snapshot.data == null
          ? _placeholder()
          : Image.file(
              snapshot.data!,
              fit: BoxFit.contain,
              cacheWidth: (widget.width * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              errorBuilder: (_, __, ___) => _placeholder(),
            ),
    );
  }

  Widget _placeholder() => const ColoredBox(
    color: AppTheme.surface,
    child: Center(child: Icon(Icons.style_outlined)),
  );
}
