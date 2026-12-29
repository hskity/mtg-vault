import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/sync_client.dart';
import '../shared/card_widgets.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, required this.store, this.syncClient});
  final CollectionStore store;
  final SyncClient? syncClient;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final SyncClient _client =
      widget.syncClient ?? SyncClient(store: widget.store);
  final _server = TextEditingController(text: SyncClient.defaultServerUrl);
  final _username = TextEditingController();
  final _password = TextEditingController();
  SyncSession? _session;
  ServerHealthStatus? _serverHealth;
  ArchidektIntegrationStatus? _archidektStatus;
  bool _archidektLoading = false;
  String? _archidektError;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _server.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    var session = await _client.loadSession();
    if (session != null && session.mustChangePassword) {
      await _client.logout();
      session = null;
    }
    final targetUrl = session?.serverUrl ?? _server.text.trim();
    ServerHealthStatus? health;
    if (targetUrl.isNotEmpty) {
      try {
        health = await _client.checkServerHealth(targetUrl);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _session = session;
      _serverHealth = health;
      if (session != null) {
        _server.text = session.serverUrl;
        _username.text = session.username;
      } else {
        _archidektStatus = null;
        _archidektLoading = false;
        _archidektError = null;
      }
      _loading = false;
    });
    if (session != null) {
      unawaited(_refreshArchidektStatus(session));
    }
  }

  Future<void> _refreshArchidektStatus(SyncSession session) async {
    if (mounted) {
      setState(() {
        _archidektLoading = true;
        _archidektError = null;
      });
    }
    try {
      final status = await _client.getArchidektStatus(session);
      if (!mounted ||
          _session?.serverUrl != session.serverUrl ||
          _session?.token != session.token) {
        return;
      }
      setState(() {
        _archidektStatus = status;
        _archidektLoading = false;
      });
    } catch (error) {
      if (!mounted ||
          _session?.serverUrl != session.serverUrl ||
          _session?.token != session.token) {
        return;
      }
      setState(() {
        _archidektLoading = false;
        _archidektError = error.toString();
      });
    }
  }

  Future<void> _refreshServerHealth(String url) async {
    ServerHealthStatus? health;
    try {
      health = await _client.checkServerHealth(url);
    } catch (_) {}
    if (!mounted) return;
    final currentUrl = _session?.serverUrl ?? _server.text.trim();
    if (currentUrl != url) return;
    setState(() => _serverHealth = health);
  }

  void _selectServerPreset(String url) {
    if (_busy) return;
    setState(() {
      _server.text = url;
      _serverHealth = null;
    });
    unawaited(_refreshServerHealth(url));
  }

  Future<void> _switchConnectedServer(String url) async {
    final session = _session;
    if (session == null || _busy) return;
    if (session.serverUrl == url) return;
    final updated = await _client.switchSessionServerUrl(session, url);
    if (!mounted) return;
    setState(() {
      _session = updated;
      _server.text = updated.serverUrl;
      _serverHealth = null;
      _archidektStatus = null;
      _archidektError = null;
    });
    unawaited(_refreshServerHealth(updated.serverUrl));
    unawaited(_refreshArchidektStatus(updated));
  }

  Future<void> _submitAuth() async {
    if (_busy) return;
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      showError(context, 'Informe usuário e senha.');
      return;
    }
    setState(() => _busy = true);
    final currentPassword = _password.text;
    try {
      final session = await _client.login(
        serverUrl: _server.text,
        username: _username.text,
        password: currentPassword,
      );
      if (!mounted) return;
      _password.clear();
      if (session.mustChangePassword) {
        setState(() => _busy = false);
        final updated = await showDialog<SyncSession>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _FirstPasswordChangeDialog(
            client: _client,
            session: session,
            currentPassword: currentPassword,
          ),
        );
        if (updated != null) {
          if (!mounted) return;
          setState(() => _session = updated);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Senha definida com sucesso!')),
          );
          unawaited(_triggerAutoSync());
          unawaited(_refreshArchidektStatus(updated));
        } else {
          await _client.logout();
          if (!mounted) return;
          setState(() {
            _session = null;
            _archidektStatus = null;
            _archidektError = null;
          });
        }
        return;
      }
      setState(() => _session = session);
      unawaited(_triggerAutoSync());
      unawaited(_refreshArchidektStatus(session));
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _triggerAutoSync() async {
    final summary = await _client.tryAutoSync(force: true);
    if (summary == null || !mounted) return;
    final refreshed = await _client.loadSession();
    if (!mounted || refreshed == null) return;
    setState(() => _session = refreshed);
  }

  Future<void> _push() async {
    final session = _session;
    if (session == null || _busy) return;
    setState(() => _busy = true);
    try {
      final summary = await _client.pushAll(session);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Enviado: ${summary.decks} decks, ${summary.cards} cartas (${summary.collections} pastas) e ${summary.matches} partidas.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pull() async {
    final session = _session;
    if (session == null || _busy) return;
    setState(() => _busy = true);
    try {
      final summary = await _client.pullAll(session);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Sincronizado: ${summary.decks} decks, ${summary.cards} cartas (${summary.collections} pastas) e ${summary.matches} partidas.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    await _client.logout();
    if (!mounted) return;
    setState(() {
      _session = null;
      _archidektStatus = null;
      _archidektLoading = false;
      _archidektError = null;
    });
  }

  Future<void> _connectArchidektFlow() async {
    final session = _session;
    if (session == null || _busy) return;
    final userCtrl = TextEditingController(
      text: _archidektStatus?.archidektUsername ?? '',
    );
    final tokenCtrl = TextEditingController();
    final credentials = await showDialog<({String username, String token})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Conectar Archidekt'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Informe seu usuário e token da API do Archidekt para habilitar push automático de decks.',
                style: Theme.of(
                  ctx,
                ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: userCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Usuário do Archidekt (opcional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tokenCtrl,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  final token = tokenCtrl.text.trim();
                  if (token.isEmpty) return;
                  Navigator.pop(ctx, (
                    username: userCtrl.text.trim(),
                    token: token,
                  ));
                },
                decoration: const InputDecoration(
                  labelText: 'Token do Archidekt',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final token = tokenCtrl.text.trim();
              if (token.isEmpty) {
                showError(ctx, 'Informe o token do Archidekt.');
                return;
              }
              Navigator.pop(ctx, (
                username: userCtrl.text.trim(),
                token: token,
              ));
            },
            child: const Text('Conectar'),
          ),
        ],
      ),
    );
    userCtrl.dispose();
    tokenCtrl.dispose();

    if (credentials == null) return;
    setState(() => _busy = true);
    try {
      final status = await _client.connectArchidekt(
        session,
        token: credentials.token,
        archidektUsername: credentials.username,
      );
      if (!mounted) return;
      setState(() {
        _archidektStatus = status;
        _archidektError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conta Archidekt conectada!')),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnectArchidektFlow() async {
    final session = _session;
    if (session == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _client.disconnectArchidekt(session);
      if (!mounted) return;
      setState(() {
        _archidektStatus = const ArchidektIntegrationStatus(connected: false);
        _archidektError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conta Archidekt desconectada.')),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareDeckFlow() async {
    final session = _session;
    if (session == null || _busy) return;
    final snap = await widget.store.exportDecksSnapshot();
    final rawDecks = (snap['decks'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    if (!mounted) return;
    if (rawDecks.isEmpty) {
      showError(context, 'Você ainda não tem decks para compartilhar.');
      return;
    }
    final chosen = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Escolha o deck para compartilhar'),
        children: [
          for (final d in rawDecks)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, d),
              child: Text(
                '${d['name']} (${(d['cards'] as List? ?? const []).length} cartas)',
              ),
            ),
        ],
      ),
    );
    if (chosen == null) return;
    setState(() => _busy = true);
    try {
      final code = await _client.shareDeck(session, chosen);
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Lista compartilhada!'),
          content: Text(
            'Código de compartilhamento: $code\n\n(Já copiado para a área de transferência. Envie este código para seus amigos importarem no app!)',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importSharedFlow() async {
    final serverUrl = _session?.serverUrl ?? _server.text.trim();
    if (serverUrl.isEmpty) {
      showError(context, 'Informe o endereço do servidor.');
      return;
    }
    setState(() => _busy = true);
    List<SharedDeckSummary> sharedList = const [];
    try {
      sharedList = await _client.listSharedDecks(serverUrl);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);

    final codeCtrl = TextEditingController();
    final selectedCode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Importar lista compartilhada'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: codeCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Código da lista (ex: AB12CD)',
                ),
              ),
              if (sharedList.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Listas recentes no servidor:',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 180,
                  child: ListView.builder(
                    itemCount: sharedList.length,
                    itemBuilder: (_, idx) {
                      final item = sharedList[idx];
                      return ListTile(
                        dense: true,
                        title: Text(item.deckName),
                        subtitle: Text(
                          '${item.ownerUsername} • ${item.format} • ${item.cardCount} cartas (${item.code})',
                        ),
                        onTap: () => Navigator.pop(ctx, item.code),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, codeCtrl.text.trim().toUpperCase()),
            child: const Text('Importar'),
          ),
        ],
      ),
    );
    codeCtrl.dispose();

    if (selectedCode == null || selectedCode.isEmpty) return;
    setState(() => _busy = true);
    try {
      final deckMap = await _client.fetchSharedDeckByCode(
        serverUrl,
        selectedCode,
      );
      final count = await widget.store.importDecksSnapshot({
        'decks': [deckMap],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Lista "${deckMap['name']}" importada!'
                : 'Lista "${deckMap['name']}" já estava atualizada.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Conta e Sincronização')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ResponsivePageBody(
                  maxWidth: 780,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_session == null) ...[
                        Text('Entrar na sua conta', style: text.titleLarge),
                        const SizedBox(height: 6),
                        Text(
                          'Conecte-se ao seu servidor MTG Vault Sync (CasaOS) para acessar seus decks de qualquer aparelho.',
                          style: text.bodyMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _server,
                          enabled: !_busy,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Endereço do servidor',
                            hintText: 'http://192.168.15.4:8090',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              key: const ValueKey('sync-preset-lan'),
                              label: const Text('Casa (LAN)'),
                              selected:
                                  _server.text.trim() ==
                                  SyncClient.localLanServerUrl,
                              onSelected: _busy
                                  ? null
                                  : (_) => _selectServerPreset(
                                      SyncClient.localLanServerUrl,
                                    ),
                            ),
                            ChoiceChip(
                              key: const ValueKey('sync-preset-tunnel'),
                              label: const Text('Fora de casa (Túnel)'),
                              selected:
                                  _server.text.trim() ==
                                  SyncClient.externalTunnelServerUrl,
                              onSelected: _busy
                                  ? null
                                  : (_) => _selectServerPreset(
                                      SyncClient.externalTunnelServerUrl,
                                    ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _username,
                          enabled: !_busy,
                          decoration: const InputDecoration(
                            labelText: 'Usuário',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: true,
                          onSubmitted: (_) => _submitAuth(),
                          decoration: const InputDecoration(labelText: 'Senha'),
                        ),
                        const SizedBox(height: 18),
                        FilledButton(
                          onPressed: _busy ? null : _submitAuth,
                          child: const Text('Entrar'),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Contas são criadas pelo administrador do servidor.',
                          textAlign: TextAlign.center,
                          style: text.bodySmall?.copyWith(color: AppTheme.muted),
                        ),
                      ] else ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Conectado como ${_session!.username}',
                                  style: text.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _session!.serverUrl,
                                  style: text.bodySmall?.copyWith(
                                    color: AppTheme.muted,
                                  ),
                                ),
                                if (_session!.serverUrl ==
                                        SyncClient.localLanServerUrl ||
                                    _session!.serverUrl ==
                                        SyncClient.externalTunnelServerUrl) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      ChoiceChip(
                                        key: const ValueKey('sync-switch-lan'),
                                        label: const Text('Casa (LAN)'),
                                        visualDensity: VisualDensity.compact,
                                        selected:
                                            _session!.serverUrl ==
                                            SyncClient.localLanServerUrl,
                                        onSelected: _busy
                                            ? null
                                            : (_) => _switchConnectedServer(
                                                SyncClient.localLanServerUrl,
                                              ),
                                      ),
                                      ChoiceChip(
                                        key: const ValueKey(
                                          'sync-switch-tunnel',
                                        ),
                                        label: const Text(
                                          'Fora de casa (Túnel)',
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        selected:
                                            _session!.serverUrl ==
                                            SyncClient.externalTunnelServerUrl,
                                        onSelected: _busy
                                            ? null
                                            : (_) => _switchConnectedServer(
                                                SyncClient
                                                    .externalTunnelServerUrl,
                                              ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Alternância automática Wi-Fi ↔ externo ativa',
                                    style: text.bodySmall?.copyWith(
                                      color: AppTheme.muted,
                                    ),
                                  ),
                                ],
                                if (_session!.lastSyncMs != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Última sincronização: ${DateTime.fromMillisecondsSinceEpoch(_session!.lastSyncMs!, isUtc: true).toLocal()}',
                                    style: text.bodySmall?.copyWith(
                                      color: AppTheme.muted,
                                    ),
                                  ),
                                ],
                                if (_serverHealth != null) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Icon(
                                        _serverHealth!.isCompatible
                                            ? Icons.verified_outlined
                                            : Icons.warning_amber_rounded,
                                        size: 16,
                                        color: _serverHealth!.isCompatible
                                            ? Colors.greenAccent
                                            : Colors.orangeAccent,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          _serverHealth!.isCompatible
                                              ? 'Servidor sincronizado (protocolo v${_serverHealth!.protocolVersion})'
                                              : 'Servidor desatualizado (v${_serverHealth!.protocolVersion}) — atualize o server.py no CasaOS',
                                          style: text.bodySmall?.copyWith(
                                            color: _serverHealth!.isCompatible
                                                ? Colors.greenAccent
                                                : Colors.orangeAccent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _busy ? null : _push,
                          icon: const Icon(Icons.cloud_upload_outlined),
                          label: const Text(
                            'Enviar tudo (Decks, Coleção e Histórico)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _pull,
                          icon: const Icon(Icons.cloud_download_outlined),
                          label: const Text(
                            'Baixar tudo (Decks, Coleção e Histórico)',
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Divider(),
                        const SizedBox(height: 12),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.extension_outlined, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Integração Archidekt',
                                        style: text.titleMedium,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Atualizar status',
                                      onPressed: (_busy || _archidektLoading)
                                          ? null
                                          : () => _refreshArchidektStatus(
                                              _session!,
                                            ),
                                      icon: const Icon(Icons.refresh, size: 18),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                if (_archidektLoading) ...[
                                  const LinearProgressIndicator(),
                                  const SizedBox(height: 8),
                                ],
                                Text(
                                  _archidektStatus?.connected == true
                                      ? 'Conectado como ${(_archidektStatus!.archidektUsername?.isNotEmpty ?? false) ? _archidektStatus!.archidektUsername! : 'Archidekt'}'
                                      : 'Desconectado',
                                  style: text.bodyMedium?.copyWith(
                                    color: _archidektStatus?.connected == true
                                        ? Colors.greenAccent
                                        : AppTheme.muted,
                                  ),
                                ),
                                if (_archidektError != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    _archidektError!,
                                    style: text.bodySmall?.copyWith(
                                      color: Theme.of(context).colorScheme.error,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    if (_archidektStatus?.connected == true)
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'archidekt-disconnect-button',
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : _disconnectArchidektFlow,
                                        icon: const Icon(Icons.link_off),
                                        label: const Text('Desconectar'),
                                      )
                                    else
                                      FilledButton.tonalIcon(
                                        key: const ValueKey(
                                          'archidekt-connect-button',
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : _connectArchidektFlow,
                                        icon: const Icon(Icons.link),
                                        label: const Text('Conectar Archidekt'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Divider(),
                        const SizedBox(height: 12),
                        Text('Compartilhar Listas', style: text.titleMedium),
                        const SizedBox(height: 8),
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : _shareDeckFlow,
                          icon: const Icon(Icons.share_outlined),
                          label: const Text(
                            'Compartilhar um deck (gerar código)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _importSharedFlow,
                          icon: const Icon(Icons.group_add_outlined),
                          label: const Text(
                            'Importar lista de outro jogador',
                          ),
                        ),
                        const SizedBox(height: 18),
                        TextButton.icon(
                          onPressed: _busy ? null : _logout,
                          icon: const Icon(Icons.logout),
                          label: const Text('Sair da conta'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _FirstPasswordChangeDialog extends StatefulWidget {
  const _FirstPasswordChangeDialog({
    required this.client,
    required this.session,
    required this.currentPassword,
  });

  final SyncClient client;
  final SyncSession session;
  final String currentPassword;

  @override
  State<_FirstPasswordChangeDialog> createState() =>
      _FirstPasswordChangeDialogState();
}

class _FirstPasswordChangeDialogState
    extends State<_FirstPasswordChangeDialog> {
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final newPw = _newPassword.text;
    final confirmPw = _confirmPassword.text;
    if (newPw.isEmpty) {
      setState(() => _error = 'Informe a nova senha.');
      return;
    }
    if (newPw != confirmPw) {
      setState(() => _error = 'As senhas não coincidem.');
      return;
    }
    if (newPw == widget.currentPassword) {
      setState(
        () => _error = 'A nova senha deve ser diferente da senha atual.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final updated = await widget.client.changePassword(
        widget.session,
        currentPassword: widget.currentPassword,
        newPassword: newPw,
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Primeiro acesso — Defina sua nova senha'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Defina uma nova senha pessoal para continuar usando sua conta.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.muted,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _newPassword,
                enabled: !_submitting,
                obscureText: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Nova senha'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _confirmPassword,
                enabled: !_submitting,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Confirmar nova senha',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Salvar nova senha'),
          ),
        ],
      ),
    );
  }
}
