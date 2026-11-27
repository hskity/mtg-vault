import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'drop_zone_stub.dart' if (dart.library.js_interop) 'drop_zone_web.dart';

/// Área que aceita arrastar e soltar links/cartas do Scryfall, EDHREC ou LigaMagic.
class ExternalDropZone extends StatefulWidget {
  const ExternalDropZone({
    super.key,
    required this.onDropPayload,
    required this.child,
  });

  final ValueChanged<String> onDropPayload;
  final Widget child;

  @override
  State<ExternalDropZone> createState() => _ExternalDropZoneState();
}

class _ExternalDropZoneState extends State<ExternalDropZone> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return buildPlatformDropZone(
      onDropText: widget.onDropPayload,
      onHoverChanged: (hover) {
        if (mounted && _hovering != hover) {
          setState(() => _hovering = hover);
        }
      },
      child: Stack(
        children: [
          widget.child,
          if (_hovering)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: AppTheme.background.withValues(alpha: 0.82),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 18,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppTheme.accent, width: 2),
                      ),
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.download_for_offline_outlined,
                            size: 42,
                            color: AppTheme.accent,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Solte a carta do Scryfall / EDHREC aqui',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
