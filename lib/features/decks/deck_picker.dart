import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/deck_import_service.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../../domain/deck.dart';
import '../../domain/deck_external_sync.dart';
import '../../domain/deck_url_importer.dart';
import '../shared/card_widgets.dart';

enum _CreateDeckMode { empty, importSource }

/// Abre o diálogo de criação de deck (vazio ou importado por URL/lista)
/// retornando o [DeckImportResult] com o deck criado e o resumo da importação.
Future<DeckImportResult?> createDeckWithImportDialog(
  BuildContext context,
  CollectionStore store, {
  ScryfallClient? api,
  LocalCatalog? catalog,
  http.Client? httpClient,
  String? proxyBaseUrl,
  bool showExtendedMeta = true,
}) {
  return showDialog<DeckImportResult>(
    context: context,
    builder: (context) => _CreateDeckDialog(
      store: store,
      api: api,
      catalog: catalog,
      httpClient: httpClient,
      proxyBaseUrl: proxyBaseUrl,
      showExtendedMeta: showExtendedMeta,
    ),
  );
}

Future<Deck?> createDeckDialog(
  BuildContext context,
  CollectionStore store, {
  ScryfallClient? api,
  LocalCatalog? catalog,
  http.Client? httpClient,
  String? proxyBaseUrl,
  bool showExtendedMeta = false,
}) async {
  final result = await createDeckWithImportDialog(
    context,
    store,
    api: api,
    catalog: catalog,
    httpClient: httpClient,
    proxyBaseUrl: proxyBaseUrl,
    showExtendedMeta: showExtendedMeta,
  );
  return result?.deck;
}

Future<Deck?> chooseOrCreateDeck(
  BuildContext context,
  CollectionStore store, {
  ScryfallClient? api,
  LocalCatalog? catalog,
  http.Client? httpClient,
  String? proxyBaseUrl,
  String title = 'Para qual deck deseja enviar?',
}) async {
  List<Deck> decks;
  try {
    decks = await store.decks();
  } catch (_) {
    if (context.mounted) {
      showError(context, 'Não foi possível carregar os decks.');
    }
    return null;
  }
  if (!context.mounted) return null;

  return showModalBottomSheet<Deck>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .75,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final deck in decks)
              ListTile(
                leading: const Icon(Icons.style_outlined),
                title: Text(deck.name),
                subtitle: Text(deck.format.label),
                onTap: () => Navigator.pop(context, deck),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Criar novo deck'),
              onTap: () async {
                final created = await createDeckDialog(
                  context,
                  store,
                  api: api,
                  catalog: catalog,
                  httpClient: httpClient,
                  proxyBaseUrl: proxyBaseUrl,
                );
                if (created != null && context.mounted) {
                  Navigator.pop(context, created);
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _CreateDeckDialog extends StatefulWidget {
  const _CreateDeckDialog({
    required this.store,
    this.api,
    this.catalog,
    this.httpClient,
    this.proxyBaseUrl,
    required this.showExtendedMeta,
  });

  final CollectionStore store;
  final ScryfallClient? api;
  final LocalCatalog? catalog;
  final http.Client? httpClient;
  final String? proxyBaseUrl;
  final bool showExtendedMeta;

  @override
  State<_CreateDeckDialog> createState() => _CreateDeckDialogState();
}

class _CreateDeckDialogState extends State<_CreateDeckDialog> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _sourceCtrl = TextEditingController();

  _CreateDeckMode _mode = _CreateDeckMode.empty;
  DeckFormat _emptyFormat = DeckFormat.commander;
  DeckFormat? _importFormatOverride;
  final _tags = <String>{};

  bool _userEditedName = false;
  bool _userEditedFormat = false;
  bool _applyingAutoFill = false;

  ImportedDeckPayload? _previewPayload;
  String? _previewSource;
  ImportedDeckPayload? _localDetectedPayload;

  bool _busy = false;
  bool _loadingPreview = false;
  int _progressCurrent = 0;
  int _progressTotal = 0;
  String _progressText = '';

  String? _nameError;
  String? _sourceError;
  String? _generalError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _sourceCtrl.dispose();
    super.dispose();
  }

  ImportedDeckPayload? get _activePreview {
    if (_mode != _CreateDeckMode.importSource) return null;
    final trimmed = _sourceCtrl.text.trim();
    if (_previewPayload != null && _previewSource == trimmed) {
      return _previewPayload;
    }
    return _localDetectedPayload;
  }

  void _setMode(_CreateDeckMode next) {
    if (_busy || _loadingPreview || _mode == next) return;
    setState(() {
      _mode = next;
      _nameError = null;
      _sourceError = null;
      _generalError = null;
    });
  }

  void _applyPayloadToFields(ImportedDeckPayload payload) {
    final suggestedName = payload.suggestedName;
    if (!_userEditedName &&
        suggestedName != null &&
        suggestedName.isNotEmpty) {
      _applyingAutoFill = true;
      _nameCtrl.text = suggestedName;
      _nameCtrl.selection = TextSelection.collapsed(
        offset: suggestedName.length,
      );
      _applyingAutoFill = false;
    }
    if (!_userEditedFormat && payload.suggestedFormat != null) {
      _importFormatOverride = payload.suggestedFormat;
    }
  }

  void _onSourceChanged(String value) {
    final trimmed = value.trim();
    if (_previewSource != trimmed) {
      _previewPayload = null;
      _previewSource = null;
    }
    ImportedDeckPayload? local;
    if (trimmed.isNotEmpty && !DeckUrlImporter.looksLikeUrl(trimmed)) {
      final parsed = DeckUrlImporter.parseTextInput(trimmed, source: 'Lista');
      if (parsed.entries.isNotEmpty) {
        local = parsed;
      }
    }
    setState(() {
      _sourceError = null;
      _generalError = null;
      _localDetectedPayload = local;
      if (local != null) {
        _applyPayloadToFields(local);
      } else if (!_userEditedName) {
        _applyingAutoFill = true;
        _nameCtrl.clear();
        _applyingAutoFill = false;
      }
      if (local == null && !_userEditedFormat) {
        _importFormatOverride = null;
      }
    });
  }

  Future<void> _pasteFromClipboard() async {
    if (_busy || _loadingPreview) return;
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() => _sourceError = 'Área de transferência vazia.');
      return;
    }
    _sourceCtrl.text = text;
    _sourceCtrl.selection = TextSelection.collapsed(offset: text.length);
    _onSourceChanged(text);
  }

  Future<void> _loadPreview() async {
    if (_busy || _loadingPreview) return;
    final trimmed = _sourceCtrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _sourceError = 'Cole um link ou lista de cartas.');
      return;
    }
    setState(() {
      _loadingPreview = true;
      _sourceError = null;
      _generalError = null;
    });
    try {
      final proxyBaseUrl =
          widget.proxyBaseUrl ??
          (kIsWeb
              ? await DeckImportService.resolveProxyBaseUrl(widget.store)
              : null);
      final payload = await DeckUrlImporter.resolveInput(
        trimmed,
        client: widget.httpClient,
        proxyBaseUrl: proxyBaseUrl,
      );
      if (!mounted) return;
      if (payload.entries.isEmpty) {
        setState(() {
          _loadingPreview = false;
          _sourceError = 'Nenhuma carta encontrada nesta fonte.';
        });
        return;
      }
      setState(() {
        _loadingPreview = false;
        _previewPayload = payload;
        _previewSource = trimmed;
        _applyPayloadToFields(payload);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingPreview = false;
        _generalError = error.toString();
      });
    }
  }

  Future<void> _submitEmpty() async {
    final deckName = _nameCtrl.text.trim();
    if (deckName.isEmpty) {
      setState(() => _nameError = 'Informe um nome.');
      return;
    }
    setState(() {
      _busy = true;
      _nameError = null;
      _generalError = null;
    });
    try {
      final created = await widget.store.createDeck(
        name: deckName,
        format: _emptyFormat,
        description: widget.showExtendedMeta ? _descCtrl.text.trim() : '',
        tags: widget.showExtendedMeta ? _tags.toList() : const [],
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        DeckImportResult(
          deck: created,
          importedEntries: 0,
          totalEntries: 0,
          notFoundNames: const [],
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _generalError = 'Não foi possível criar o deck.';
      });
    }
  }

  Future<void> _submitImport() async {
    final trimmedSource = _sourceCtrl.text.trim();
    if (trimmedSource.isEmpty) {
      setState(() => _sourceError = 'Cole um link ou lista de cartas.');
      return;
    }
    setState(() {
      _busy = true;
      _sourceError = null;
      _generalError = null;
      _progressCurrent = 0;
      _progressTotal = 0;
      _progressText = DeckUrlImporter.looksLikeUrl(trimmedSource)
          ? 'Buscando lista do link...'
          : 'Analisando lista de cartas...';
    });

    final ownedApi = widget.api == null
        ? ScryfallClient(cache: widget.store)
        : null;
    final api = widget.api ?? ownedApi!;

    try {
      final payload =
          (_previewPayload != null && _previewSource == trimmedSource)
          ? _previewPayload!
          : await DeckUrlImporter.resolveInput(
              trimmedSource,
              client: widget.httpClient,
              proxyBaseUrl:
                  widget.proxyBaseUrl ??
                  (kIsWeb
                      ? await DeckImportService.resolveProxyBaseUrl(
                          widget.store,
                        )
                      : null),
            );
      if (!mounted) return;
      if (payload.entries.isEmpty) {
        setState(() {
          _busy = false;
          _progressText = '';
          _sourceError = 'Nenhuma carta encontrada nesta fonte.';
        });
        return;
      }

      _applyPayloadToFields(payload);
      setState(() {
        _previewPayload = payload;
        _previewSource = trimmedSource;
        _progressTotal = payload.entries.length;
        _progressText = 'Resolvendo cartas (0/${payload.entries.length})...';
      });

      final nameText = _nameCtrl.text.trim();
      final result = await DeckImportService.createAndImportDeck(
        store: widget.store,
        api: api,
        payload: payload,
        catalog: widget.catalog,
        nameOverride: nameText.isNotEmpty ? nameText : null,
        formatOverride: _importFormatOverride,
        descriptionOverride: widget.showExtendedMeta
            ? _descCtrl.text.trim()
            : null,
        extraTags: widget.showExtendedMeta ? _tags.toList() : const [],
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() {
            _progressCurrent = completed;
            _progressTotal = total;
            _progressText = 'Resolvendo cartas ($completed/$total)...';
          });
        },
      );
      if (DeckUrlImporter.looksLikeUrl(trimmedSource) &&
          result.deck.id != null) {
        await DeckExternalSync.saveSourceLink(
          widget.store,
          result.deck.id!,
          DeckSourceLink(
            url: trimmedSource,
            source:
                payload.source ??
                DeckExternalSync.inferSourceFromUrl(trimmedSource),
            lastSyncedAt: DateTime.now(),
          ),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progressText = '';
        _generalError = error.toString();
      });
    } finally {
      ownedApi?.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _activePreview;
    final detectedFormat = preview?.suggestedFormat;
    final detectedName = preview?.suggestedName;
    final locked = _busy || _loadingPreview;

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Novo Deck'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ModeTabs(
                  mode: _mode,
                  enabled: !locked,
                  onChanged: _setMode,
                ),
                const SizedBox(height: 14),
                if (_mode == _CreateDeckMode.empty) ...[
                  TextField(
                    controller: _nameCtrl,
                    enabled: !locked,
                    autofocus: true,
                    maxLength: 80,
                    decoration: InputDecoration(
                      labelText: 'Nome do deck',
                      hintText: 'Ex: Atraxa Superfriends',
                      errorText: _nameError,
                    ),
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<DeckFormat>(
                    key: ValueKey('empty_format_${_emptyFormat.name}'),
                    initialValue: _emptyFormat,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Formato'),
                    items: DeckFormat.values
                        .map(
                          (f) => DropdownMenuItem(
                            value: f,
                            child: Text(
                              f.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: locked
                        ? null
                        : (v) {
                            if (v != null) setState(() => _emptyFormat = v);
                          },
                  ),
                  if (widget.showExtendedMeta) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      enabled: !locked,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notas / Estratégia (opcional)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Tags (estilo Archidekt)'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final tag in Deck.suggestedTags.take(12))
                          FilterChip(
                            label: Text(tag),
                            selected: _tags.contains(tag),
                            onSelected: locked
                                ? null
                                : (selected) => setState(() {
                                    if (selected) {
                                      _tags.add(tag);
                                    } else {
                                      _tags.remove(tag);
                                    }
                                  }),
                          ),
                      ],
                    ),
                  ],
                ] else ...[
                  TextField(
                    controller: _sourceCtrl,
                    enabled: !locked,
                    minLines: 3,
                    maxLines: 5,
                    decoration: InputDecoration(
                      labelText: 'URL ou lista de cartas',
                      hintText:
                          'https://moxfield.com/decks/...\nhttps://archidekt.com/decks/...\nou cole texto / CSV',
                      errorText: _sourceError,
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: 'Colar',
                        onPressed: locked ? null : _pasteFromClipboard,
                        icon: const Icon(Icons.content_paste),
                      ),
                    ),
                    onChanged: _onSourceChanged,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: locked ? null : _loadPreview,
                          icon: _loadingPreview
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.preview_outlined, size: 18),
                          label: Text(
                            _loadingPreview
                                ? 'Carregando prévia...'
                                : 'Carregar prévia',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (preview != null) ...[
                    const SizedBox(height: 8),
                    _ImportPreviewBanner(payload: preview),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameCtrl,
                    enabled: !locked,
                    maxLength: 80,
                    decoration: InputDecoration(
                      labelText: 'Nome do deck',
                      hintText: detectedName != null
                          ? 'Auto: $detectedName'
                          : 'Opcional — preenche do link/lista',
                    ),
                    onChanged: (_) {
                      if (!_applyingAutoFill) {
                        _userEditedName = _nameCtrl.text.trim().isNotEmpty;
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<DeckFormat?>(
                    key: ValueKey(
                      'import_format_${_importFormatOverride?.name ?? 'auto'}_${detectedFormat?.name ?? 'none'}',
                    ),
                    initialValue: _importFormatOverride,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Formato'),
                    items: [
                      DropdownMenuItem<DeckFormat?>(
                        value: null,
                        child: Text(
                          detectedFormat != null
                              ? 'Automático (${detectedFormat.label})'
                              : 'Automático (do link/lista)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final f in DeckFormat.values)
                        DropdownMenuItem<DeckFormat?>(
                          value: f,
                          child: Text(
                            f.label,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: locked
                        ? null
                        : (v) => setState(() {
                            _importFormatOverride = v;
                            _userEditedFormat = v != null;
                          }),
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: 14),
                  LinearProgressIndicator(
                    value: _progressTotal > 0
                        ? (_progressCurrent / _progressTotal).clamp(0.0, 1.0)
                        : null,
                  ),
                  if (_progressText.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      _progressText,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.muted,
                      ),
                    ),
                  ],
                ],
                if (_generalError != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.error.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _generalError!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: locked
                ? null
                : (_mode == _CreateDeckMode.empty
                      ? _submitEmpty
                      : _submitImport),
            child: Text(
              _mode == _CreateDeckMode.empty ? 'Criar' : 'Importar e criar',
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTabs extends StatelessWidget {
  const _ModeTabs({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final _CreateDeckMode mode;
  final bool enabled;
  final ValueChanged<_CreateDeckMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ModeTabButton(
              label: 'Criar vazio',
              selected: mode == _CreateDeckMode.empty,
              enabled: enabled,
              onTap: () => onChanged(_CreateDeckMode.empty),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _ModeTabButton(
              label: 'Importar por URL / Lista',
              selected: mode == _CreateDeckMode.importSource,
              enabled: enabled,
              onTap: () => onChanged(_CreateDeckMode.importSource),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.accent : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: selected ? AppTheme.background : AppTheme.foreground,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _ImportPreviewBanner extends StatelessWidget {
  const _ImportPreviewBanner({required this.payload});

  final ImportedDeckPayload payload;

  @override
  Widget build(BuildContext context) {
    final totalCards = payload.entries.fold<int>(
      0,
      (sum, e) => sum + e.quantity,
    );
    final commanders = payload.entries
        .where((e) => e.zone == DeckZone.commander)
        .map((e) => e.name)
        .toList();
    final parts = <String>[
      if (payload.source != null && payload.source!.isNotEmpty)
        payload.source!,
      if (payload.suggestedFormat != null) payload.suggestedFormat!.label,
      '$totalCards ${totalCards == 1 ? 'carta' : 'cartas'}',
      if (payload.customCategories.isNotEmpty)
        '${payload.customCategories.length} categorias',
    ];

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            parts.join(' · '),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppTheme.accent,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (commanders.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'Comandante: ${commanders.join(' & ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
