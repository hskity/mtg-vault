import 'package:flutter/material.dart';
import '../../data/edition_library.dart';
import '../../data/scryfall_client.dart';
import '../shared/card_widgets.dart';

class EditionLibraryScreen extends StatefulWidget {
  const EditionLibraryScreen({
    super.key,
    required this.library,
    required this.api,
  });
  final EditionLibrary library;
  final ScryfallClient api;
  @override
  State<EditionLibraryScreen> createState() => _EditionLibraryScreenState();
}

class _EditionLibraryScreenState extends State<EditionLibraryScreen> {
  final _code = TextEditingController();
  bool _busy = false, _cancelled = false;
  String _progress = '';
  double? _fraction;
  @override
  void dispose() {
    _cancelled = true;
    _code.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    try {
      final code = EditionLibrary.validCode(_code.text);
      await widget.library.select({...widget.library.selected, code});
      if (mounted) setState(() => _code.clear());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _download(String code) async {
    setState(() {
      _busy = true;
      _cancelled = false;
      _progress = 'Consultando tamanho da edição…';
      _fraction = null;
    });
    try {
      final info = await widget.api.editionInfo(code);
      if (!mounted || _cancelled) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Baixar ${info['name'] ?? code}?'),
          content: Text(
            '${info['card_count'] ?? '?'} cartas principais, além de idiomas e variantes. Estimativa inicial: ${((info['card_count'] as int? ?? 0) * 6 / 1024).toStringAsFixed(1)} MB; o tamanho real será mostrado durante o download. Limite: 20 MB por edição. Imagens não são baixadas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Baixar dados'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      final cards = await widget.api.downloadEdition(
        code,
        current: () => mounted && !_cancelled,
        progress: (count, total, bytes) {
          if (mounted && !_cancelled)
            setState(() {
              _fraction = total > 0 ? count / total : null;
              _progress =
                  '$count/$total impressões · ${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
            });
        },
      );
      if (!mounted || _cancelled) return;
      await widget.library.save(code, cards);
      if (mounted)
        setState(
          () =>
              _progress = '${cards.length} impressões disponíveis localmente.',
        );
    } catch (e) {
      if (mounted)
        setState(
          () => _progress = _cancelled
              ? 'Download cancelado. Dados anteriores preservados.'
              : e.toString(),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edições da sessão')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Escolha até cinco edições. São preferências de busca; outra edição legível continua válida. Dados locais não significam reconhecimento visual offline.',
        ),
        TextField(
          controller: _code,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Código da edição (ex.: m11, dsk)',
          ),
          onSubmitted: (_) => _add(),
        ),
        FilledButton(
          onPressed: _busy ? null : _add,
          child: const Text('Adicionar edição'),
        ),
        if (_busy) ...[
          LinearProgressIndicator(value: _fraction),
          TextButton(
            onPressed: () => setState(() {
              _cancelled = true;
              _progress = 'Cancelando após a consulta em curso…';
            }),
            child: const Text('Cancelar download'),
          ),
        ],
        Text(_progress),
        for (final code in widget.library.selected)
          Card(
            child: ListTile(
              title: Text(code.toUpperCase()),
              subtitle: Text(
                widget.library.snapshots[code] == null
                    ? 'Sem dados locais'
                    : '${widget.library.snapshots[code]!.cards.length} impressões · ${(widget.library.snapshots[code]!.bytes / 1024 / 1024).toStringAsFixed(2)} MB · ${widget.library.snapshots[code]!.stale ? 'atualização recomendada' : 'dados recentes'}',
              ),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: 'Baixar ou atualizar dados',
                    onPressed: _busy ? null : () => _download(code),
                    icon: const Icon(Icons.download),
                  ),
                  IconButton(
                    tooltip: 'Remover dados e preferência',
                    onPressed: _busy
                        ? null
                        : () async {
                            await widget.library.select(
                              {...widget.library.selected}..remove(code),
                            );
                            if (mounted) setState(() {});
                          },
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        const Text(
          'Dados vencem após sete dias e recebem aviso. Atualizar é uma ação explícita. Download incompleto não substitui a edição local. Nenhum download de imagens ocorre nesta tela.',
        ),
      ],
    ),
  );
}
