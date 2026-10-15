import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../shared/card_widgets.dart';

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.catalog, required this.api});
  final LocalCatalog catalog;
  final ScryfallClient api;
  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  static const files = MethodChannel('br.com.henrique.mtg_vault/files');
  bool _busy = false, _cancel = false;
  String _status = '';
  @override
  void dispose() {
    _cancel = true;
    super.dispose();
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _cancel = false;
      _status = 'Escolha o pacote baixado do notebook ou servidor.';
    });
    try {
      final bytes = await files.invokeMethod<Uint8List>('openCatalog');
      if (bytes == null || !mounted || _cancel) return;
      setState(
        () =>
            _status = 'Conferindo integridade e cobertura no catálogo oficial…',
      );
      await widget.catalog.importPackage(
        bytes,
        api: widget.api,
        current: () => mounted && !_cancel,
      );
      if (mounted)
        setState(
          () => _status =
              'Pacote atualizado. Suas coleções e leituras foram preservadas.',
        );
    } catch (error) {
      if (mounted)
        showError(
          context,
          _cancel ? 'Importação cancelada. Base anterior preservada.' : error,
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.catalog;
    return Scaffold(
      appBar: AppBar(title: const Text('Reconhecimento no aparelho')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${c.identityCount} cartas · ${c.cards.length} impressões · ${c.referenceCount} referências',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            'Pacote: ${c.version}\n${c.fresh ? 'Dados recentes' : 'Atualização recomendada'}',
          ),
          const SizedBox(height: 12),
          const Text(
            'Esta base cobre as cartas declaradas no pacote. Outras cartas continuam usando OCR e busca online. A imagem sugere candidatos; nome e detalhes ajudam a escolher a impressão.',
          ),
          const SizedBox(height: 12),
          const Text(
            'O pacote inicial acompanha o aplicativo. Pacotes novos podem ser preparados no notebook e distribuídos pelo servidor, sem enviar suas fotos. Limite por pacote: 32 MB; o cache de imagens permanece limitado separadamente.',
          ),
          FilledButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.file_open),
            label: const Text('Importar pacote de referência'),
          ),
          if (_busy) ...[
            const LinearProgressIndicator(),
            TextButton(
              onPressed: () => setState(() => _cancel = true),
              child: const Text('Cancelar importação'),
            ),
          ],
          Text(_status),
          const SizedBox(height: 12),
          const Text(
            'Importação incompleta ou inválida preserva a base anterior. Suas coleções, acabamentos e escolhas manuais não são substituídos pelo catálogo.',
          ),
        ],
      ),
    );
  }
}
