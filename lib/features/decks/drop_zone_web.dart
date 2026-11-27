import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';

@JS('window.addEventListener')
external void _addWindowListener(String type, JSFunction listener);

@JS('window.removeEventListener')
external void _removeWindowListener(String type, JSFunction listener);

Widget buildPlatformDropZone({
  required Widget child,
  required ValueChanged<String> onDropText,
  required ValueChanged<bool> onHoverChanged,
}) {
  return _WebDropZone(
    onDropText: onDropText,
    onHoverChanged: onHoverChanged,
    child: child,
  );
}

class _WebDropZone extends StatefulWidget {
  const _WebDropZone({
    required this.child,
    required this.onDropText,
    required this.onHoverChanged,
  });

  final Widget child;
  final ValueChanged<String> onDropText;
  final ValueChanged<bool> onHoverChanged;

  @override
  State<_WebDropZone> createState() => _WebDropZoneState();
}

class _WebDropZoneState extends State<_WebDropZone> {
  late final JSFunction _onDragOver;
  late final JSFunction _onDragLeave;
  late final JSFunction _onDrop;

  @override
  void initState() {
    super.initState();
    _onDragOver = ((JSObject event) {
      event.callMethod('preventDefault'.toJS);
      widget.onHoverChanged(true);
    }).toJS;
    _onDragLeave = ((JSObject event) {
      widget.onHoverChanged(false);
    }).toJS;
    _onDrop = ((JSObject event) {
      event.callMethod('preventDefault'.toJS);
      widget.onHoverChanged(false);
      final dt = event['dataTransfer'] as JSObject?;
      if (dt == null) return;
      final uriList = (dt.callMethod('getData'.toJS, 'text/uri-list'.toJS) as JSString?)?.toDart ?? '';
      final plain = (dt.callMethod('getData'.toJS, 'text/plain'.toJS) as JSString?)?.toDart ?? '';
      final payload = uriList.trim().isNotEmpty ? uriList.trim() : plain.trim();
      if (payload.isNotEmpty) {
        widget.onDropText(payload);
      }
    }).toJS;

    _addWindowListener('dragover', _onDragOver);
    _addWindowListener('dragleave', _onDragLeave);
    _addWindowListener('drop', _onDrop);
  }

  @override
  void dispose() {
    _removeWindowListener('dragover', _onDragOver);
    _removeWindowListener('dragleave', _onDragLeave);
    _removeWindowListener('drop', _onDrop);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
