import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/catalog_distribution.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../shared/card_widgets.dart';

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({
    super.key,
    required this.catalog,
    required this.api,
    this.distribution,
  });
  final LocalCatalog catalog;
  final ScryfallClient api;
  final CatalogDistribution? distribution;
  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  static const files = MethodChannel('br.com.henrique.mtg_vault/files');
  late final sync = widget.distribution ?? CatalogDistribution(widget.catalog);
  late final address = TextEditingController(text: sync.server);
  bool _busy = false, _cancel = false;
  String _status = '';
  late final Future<Map<String, dynamic>> _snapshotInfo = rootBundle
      .loadString('assets/catalogs/catalog_031_info.json')
      .then((value) => jsonDecode(value) as Map<String, dynamic>);
  @override
  void dispose() {
    _cancel = true;
    address.dispose();
    super.dispose();
  }

  Future<void> _update({bool legacy = false}) async {
    setState(() {
      _busy = true;
      _cancel = false;
      _status = legacy
          ? 'Escolha o arquivo baixado.'
          : 'Conectando ao servidor…';
    });
    try {
      if (legacy) {
        final bytes = await files.invokeMethod<Uint8List>('openCatalog');
        if (bytes == null || !mounted || _cancel) return;
        setState(() => _status = 'Conferindo o pacote com o catálogo oficial…');
        await sync.importLegacy(
          bytes,
          api: widget.api,
          current: () => mounted && !_cancel,
        );
      } else {
        await sync.synchronize(
          address: address.text,
          current: () => mounted && !_cancel,
          progress: (done, total, downloaded) {
            if (mounted)
              setState(
                () => _status =
                    '$done/$total pacotes · ${(downloaded / 1024 / 1024).toStringAsFixed(1)} MB baixados',
              );
          },
        );
      }
      if (mounted)
        setState(
          () => _status = 'Base atualizada. Coleções e leituras preservadas.',
        );
    } catch (error) {
      if (mounted)
        showError(
          context,
          _cancel ? 'Atualização cancelada. Base anterior preservada.' : error,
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
            '${c.identityCount} cartas · ${c.cards.length} impressões no histórico · ${c.referenceCount} referências',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            '${c.packageCount} pacotes consultados em conjunto · ${c.fresh ? 'verificação recente' : 'atualização recomendada'}',
          ),
          FutureBuilder<Map<String, dynamic>>(
            future: _snapshotInfo,
            builder: (context, snapshot) {
              final info = snapshot.data;
              if (info == null) return const SizedBox.shrink();
              final sets = (info['sets'] as List)
                  .where(
                    (s) => (info['selected_sets'] as List).contains(s['code']),
                  )
                  .map(
                    (s) =>
                        '${(s['code'] as String).toUpperCase()}: ${s['downloaded_unique_ids']}',
                  )
                  .join(' · ');
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Star Trek · fonte conferida em ${info['as_of']}\n'
                  '$sets\n'
                  '${info['english_prints_bundled']} impressões em inglês no pacote local. '
                  'Cobertura da coleção, sem afirmar histórico completo de reimpressões. '
                  'Promos de pré-release e idiomas ausentes na fonte permanecem pendentes.',
                ),
              );
            },
          ),
          if (sync.installedBytes > 0)
            Text(
              '${(sync.installedBytes / 1024 / 1024).toStringAsFixed(1)} MB de pacotes no aparelho',
            ),
          if (sync.lastWarning.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(sync.lastWarning),
            ),
          const SizedBox(height: 16),
          const Text(
            'Servidor de referências',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          TextField(
            controller: address,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Endereço do servidor',
              hintText: CatalogDistribution.defaultServer,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Na mesma rede do servidor, baixe os índices compactos. As imagens completas ficam no servidor. Somente pacotes novos ou alterados são transferidos; não enviamos suas fotos.',
          ),
          FilledButton.icon(
            onPressed: _busy ? null : () => _update(),
            icon: const Icon(Icons.sync),
            label: const Text('Verificar e atualizar pelo servidor'),
          ),
          if (_busy) ...[
            const LinearProgressIndicator(),
            TextButton(
              onPressed: () => setState(() => _cancel = true),
              child: const Text('Cancelar atualização'),
            ),
          ],
          Text(_status),
          const Divider(height: 32),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _update(legacy: true),
            icon: const Icon(Icons.file_open),
            label: const Text('Importar arquivo da versão anterior'),
          ),
          const SizedBox(height: 12),
          const Text(
            'Atualizações são aplicadas ao conjunto inteiro. Se faltar um pacote, a assinatura não conferir ou a transferência falhar, a base anterior continua ativa. Suas coleções e escolhas manuais não são substituídas.',
          ),
          const SizedBox(height: 12),
          const Text(
            'O recorte de imagens não prova impressão única. O histórico completo em inglês dessas identidades é verificado separadamente. Cartas fora da cobertura continuam pelo OCR e busca online.',
          ),
        ],
      ),
    );
  }
}
