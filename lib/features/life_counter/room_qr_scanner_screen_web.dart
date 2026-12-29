import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'companion_models.dart';

/// Versão Web do leitor de sala: permite informar código ou link `mtgvault://`
/// manualmente (leitura de QR por câmera está disponível no app Android).
class RoomQrScannerScreen extends StatefulWidget {
  const RoomQrScannerScreen({super.key});

  @override
  State<RoomQrScannerScreen> createState() => _RoomQrScannerScreenState();
}

class _RoomQrScannerScreenState extends State<RoomQrScannerScreen> {
  final TextEditingController _manualCodeCtrl = TextEditingController();
  String? _statusMessage;

  @override
  void dispose() {
    _manualCodeCtrl.dispose();
    super.dispose();
  }

  void _submitManualCode() {
    final parsed = RoomQrCodec.parse(_manualCodeCtrl.text);
    if (parsed == null) {
      setState(() {
        _statusMessage =
            'Informe um código válido (ex: AB12CD) ou link mtgvault://.';
      });
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(title: const Text('Entrar na Sala Ao Vivo')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.qr_code_2,
                  size: 56,
                  color: AppTheme.accent,
                ),
                const SizedBox(height: 14),
                const Text(
                  'Leitura de QR por câmera está disponível no app Android. Digite o código ou link da sala abaixo.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.muted),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _manualCodeCtrl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Código ou link da sala',
                    hintText: 'Ex: AB12CD',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _submitManualCode(),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _statusMessage!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _submitManualCode,
                  child: const Text('Conectar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
