import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../../data/collection_store.dart';
import '../../data/scan_decision_journal.dart';
import '../shared/card_widgets.dart';

Future<void> exportScanDiagnostics(
  BuildContext context,
  CollectionStore store,
) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Exportar diagnóstico das leituras?'),
      content: const Text(
        'Contém até 200 tentativas recentes, trechos do título e rodapé, nome em inglês e motivo da edição escolhida. Não inclui fotos. Você escolhe onde salvar; nada é enviado automaticamente.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Salvar diagnóstico'),
        ),
      ],
    ),
  );
  if (yes != true || !context.mounted) return;
  try {
    final report = await ScanDecisionJournal(store).export();
    final saved = await const MethodChannel('br.com.henrique.mtg_vault/files')
        .invokeMethod<bool>('saveDiagnostic', {
          'name':
              'MTG_Vault_diagnostico_${DateTime.now().millisecondsSinceEpoch}.json',
          'bytes': Uint8List.fromList(utf8.encode(report)),
        });
    if (context.mounted && saved == true)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Diagnóstico salvo.')));
  } catch (_) {
    if (context.mounted)
      showError(context, 'Não foi possível exportar o diagnóstico.');
  }
}
