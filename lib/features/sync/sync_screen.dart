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
  String? _authError;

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
    if (!mounted) return;
    setState(() {
      _session = session;
      _serverHealth = null;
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
      unawaited(_refreshServerHealth(session.serverUrl));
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
    } catch (_) {
      if (!mounted ||
          _session?.serverUrl != session.serverUrl ||
          _session?.token != session.token) {
        return;
      }
      setState(() {
        _archidektLoading = false;
        _archidektError = 'Não foi possível verificar o status do Archidekt.';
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
  }

  String _formatSyncTime(int lastSyncMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(
      lastSyncMs,
      isUtc: true,
    ).toLocal();
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day/$month/${dt.year} $hour:$minute';
  }

  String _friendlyAuthError(Object error) {
    if (error is SyncException) {
      return error.message;
    }
    final text = error.toString();
    if (error is TimeoutException || text.contains('TimeoutException')) {
      return 'O servidor não respondeu a tempo. Verifique sua conexão ou se o servidor está ativo.';
    }
    if (text.contains('XMLHttpRequest') ||
        text.contains('ClientException') ||
        text.contains('SocketException') ||
        text.contains('Failed host lookup')) {
      return 'Não foi possível conectar ao servidor. Verifique sua internet ou tente novamente em instantes.';
    }
    return 'Não foi possível entrar agora. Tente novamente.';
  }

  Future<void> _submitAuth() async {
    if (_busy) return;
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _authError = 'Informe usuário e senha.');
      return;
    }
    setState(() {
      _busy = true;
      _authError = null;
    });
    final currentPassword = _password.text;
    try {
      final session = await _client.login(
        serverUrl: _server.text,
        username: _username.text,
        password: currentPassword,
      );
      if (!mounted) return;
      _password.clear();
      var activeSession = session;
      if (activeSession.mustChangePassword) {
        setState(() => _busy = false);
        final updated = await showDialog<SyncSession>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _FirstPasswordChangeDialog(
            client: _client,
            session: activeSession,
            currentPassword: currentPassword,
          ),
        );
        if (updated == null) {
          await _client.logout();
          if (!mounted) return;
          setState(() {
            _session = null;
            _archidektStatus = null;
            _archidektError = null;
          });
          return;
        }
        activeSession = updated;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Senha definida com sucesso!')),
          );
        }
      }
      if (!activeSession.emailVerified) {
        if (!mounted) return;
        setState(() => _busy = false);
        final verified = await showDialog<SyncSession>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _EmailVerificationDialog(
            client: _client,
            session: activeSession,
          ),
        );
        if (verified == null) {
          await _client.logout();
          if (!mounted) return;
          setState(() {
            _session = null;
            _archidektStatus = null;
            _archidektError = null;
          });
          return;
        }
        activeSession = verified;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('E-mail verificado com sucesso!')),
          );
        }
      }
      if (!mounted) return;
      setState(() => _session = activeSession);
      unawaited(_triggerAutoSync());
      unawaited(_refreshArchidektStatus(activeSession));
    } catch (error) {
      if (mounted) {
        setState(() => _authError = _friendlyAuthError(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openForgotPasswordDialog() async {
    if (_busy) return;
    final serverUrl = _server.text.trim().isEmpty
        ? SyncClient.defaultServerUrl
        : _server.text.trim();
    final resetOk = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ForgotPasswordDialog(
        client: _client,
        serverUrl: serverUrl,
        initialIdentifier: _username.text.trim(),
      ),
    );
    if (resetOk == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Senha redefinida com sucesso! Faça login com a nova senha.'),
        ),
      );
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
    final credentials =
        await showDialog<({String username, String accessKey, String password})>(
          context: context,
          builder: (_) => _ArchidektConnectDialog(
            initialUsername: _archidektStatus?.archidektUsername ?? '',
          ),
        );

    if (credentials == null) return;
    setState(() => _busy = true);
    try {
      final status = await _client.connectArchidekt(
        session,
        token: credentials.accessKey.isEmpty ? null : credentials.accessKey,
        password: credentials.password.isEmpty ? null : credentials.password,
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
                          'Acesse seus decks e sua coleção sincronizados na nuvem.',
                          style: text.bodyMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 16),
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
                        if (_authError != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            key: const ValueKey('sync-auth-error'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.errorContainer.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Theme.of(
                                  context,
                                ).colorScheme.error.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.error_outline,
                                  size: 18,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _authError!,
                                    style: text.bodySmall?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        FilledButton(
                          onPressed: _busy ? null : _submitAuth,
                          child: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('Entrar'),
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.center,
                          child: TextButton(
                            onPressed: _busy ? null : _openForgotPasswordDialog,
                            child: const Text('Esqueci minha senha'),
                          ),
                        ),
                        const SizedBox(height: 6),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 8),
                          title: Text(
                            'Configuração avançada',
                            style: text.bodySmall?.copyWith(
                              color: AppTheme.muted,
                            ),
                          ),
                          children: [
                            TextField(
                              controller: _server,
                              enabled: !_busy,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Endereço do servidor',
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
                          ],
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
                                if (_session!.lastSyncMs != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Última sincronização: ${_formatSyncTime(_session!.lastSyncMs!)}',
                                    style: text.bodySmall?.copyWith(
                                      color: AppTheme.muted,
                                    ),
                                  ),
                                ],
                                if (_serverHealth != null &&
                                    !_serverHealth!.isCompatible) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.warning_amber_rounded,
                                        size: 16,
                                        color: Colors.orangeAccent,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Atualização do servidor necessária para sincronização completa.',
                                          style: text.bodySmall?.copyWith(
                                            color: Colors.orangeAccent,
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

class _EmailVerificationDialog extends StatefulWidget {
  const _EmailVerificationDialog({
    required this.client,
    required this.session,
  });

  final SyncClient client;
  final SyncSession session;

  @override
  State<_EmailVerificationDialog> createState() =>
      _EmailVerificationDialogState();
}

class _EmailVerificationDialogState extends State<_EmailVerificationDialog> {
  late final TextEditingController _email = TextEditingController(
    text: widget.session.email ?? '',
  );
  final _code = TextEditingController();
  bool _submitting = false;
  bool _codeSent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_submitting) return;
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Informe um e-mail válido.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.client.requestEmailVerification(widget.session, email);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _codeSent = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _confirmCode() async {
    if (_submitting) return;
    final email = _email.text.trim();
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Informe o código recebido por e-mail.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final updated = await widget.client.confirmEmailVerification(
        widget.session,
        email: email,
        code: code,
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
        title: const Text('Verificar e-mail'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _codeSent
                    ? 'Digite o código de 6 dígitos enviado para ${_email.text.trim()}.'
                    : 'Cadastre e verifique um e-mail para proteger sua conta e permitir recuperação de senha.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppTheme.muted,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _email,
                enabled: !_submitting && !_codeSent,
                keyboardType: TextInputType.emailAddress,
                textInputAction: _codeSent
                    ? TextInputAction.next
                    : TextInputAction.done,
                onSubmitted: _codeSent ? null : (_) => _sendCode(),
                decoration: const InputDecoration(labelText: 'E-mail'),
              ),
              if (_codeSent) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _code,
                  enabled: !_submitting,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 6,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _confirmCode(),
                  decoration: const InputDecoration(
                    labelText: 'Código de verificação',
                    counterText: '',
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _submitting ? null : _sendCode,
                    child: const Text('Reenviar código'),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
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
            onPressed: _submitting
                ? null
                : (_codeSent ? _confirmCode : _sendCode),
            child: _submitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_codeSent ? 'Confirmar' : 'Enviar código'),
          ),
        ],
      ),
    );
  }
}

class _ForgotPasswordDialog extends StatefulWidget {
  const _ForgotPasswordDialog({
    required this.client,
    required this.serverUrl,
    this.initialIdentifier = '',
  });

  final SyncClient client;
  final String serverUrl;
  final String initialIdentifier;

  @override
  State<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<_ForgotPasswordDialog> {
  late final TextEditingController _identifier = TextEditingController(
    text: widget.initialIdentifier,
  );
  final _code = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _submitting = false;
  bool _codeSent = false;
  String? _infoMessage;
  String? _error;

  @override
  void dispose() {
    _identifier.dispose();
    _code.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_submitting) return;
    final identifier = _identifier.text.trim();
    if (identifier.isEmpty) {
      setState(() => _error = 'Informe seu usuário ou e-mail.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final msg = await widget.client.forgotPassword(
        serverUrl: widget.serverUrl,
        identifier: identifier,
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _codeSent = true;
        _infoMessage = msg;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _resetPassword() async {
    if (_submitting) return;
    final identifier = _identifier.text.trim();
    final code = _code.text.trim();
    final newPw = _newPassword.text;
    final confirmPw = _confirmPassword.text;
    if (code.isEmpty) {
      setState(() => _error = 'Informe o código recebido por e-mail.');
      return;
    }
    if (newPw.isEmpty) {
      setState(() => _error = 'Informe a nova senha.');
      return;
    }
    if (newPw != confirmPw) {
      setState(() => _error = 'As senhas não coincidem.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.client.resetPassword(
        serverUrl: widget.serverUrl,
        identifier: identifier,
        code: code,
        newPassword: newPw,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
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
    return AlertDialog(
      title: const Text('Recuperar senha'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _codeSent
                  ? (_infoMessage ??
                        'Informe o código de 6 dígitos enviado para seu e-mail e defina a nova senha.')
                  : 'Informe seu nome de usuário ou e-mail verificado para receber um código de recuperação.',
              style: theme.textTheme.bodySmall?.copyWith(color: AppTheme.muted),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _identifier,
              enabled: !_submitting && !_codeSent,
              textInputAction: _codeSent
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: _codeSent ? null : (_) => _sendCode(),
              decoration: const InputDecoration(
                labelText: 'Usuário ou e-mail',
              ),
            ),
            if (_codeSent) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _code,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 6,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Código de 6 dígitos',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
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
                onSubmitted: (_) => _resetPassword(),
                decoration: const InputDecoration(
                  labelText: 'Confirmar nova senha',
                ),
              ),
            ],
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
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submitting
              ? null
              : (_codeSent ? _resetPassword : _sendCode),
          child: _submitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_codeSent ? 'Redefinir senha' : 'Enviar código'),
        ),
      ],
    );
  }
}


class _ArchidektConnectDialog extends StatefulWidget {
  const _ArchidektConnectDialog({required this.initialUsername});

  final String initialUsername;

  @override
  State<_ArchidektConnectDialog> createState() =>
      _ArchidektConnectDialogState();
}

class _ArchidektConnectDialogState extends State<_ArchidektConnectDialog> {
  static const _archidektExtractorScript =
      "(()=>{const m=document.cookie.match(/(?:^|;\\s*)(?:jwt|token|auth_token)=([^;]+)/i);const t=m?.[1]||localStorage.getItem('token')||localStorage.getItem('jwt')||'';if(!t){alert('Faça login no Archidekt e abra um deck, ou copie Authorization: JWT na aba Rede (F12).');return;}navigator.clipboard.writeText(t).then(()=>alert('Chave copiada! Volte ao MTG Vault e clique em Colar e Conectar.'));})()";

  late final TextEditingController _userCtrl = TextEditingController(
    text: widget.initialUsername,
  );
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _keyCtrl = TextEditingController();
  bool _useLogin = true;
  String? _notice;
  bool _isWarning = false;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passwordCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  String _sanitizeKey(String raw) {
    var clean = raw.trim();
    for (final prefix in const ['Authorization:', 'JWT ', 'Bearer ']) {
      if (clean.toLowerCase().startsWith(prefix.toLowerCase())) {
        clean = clean.substring(prefix.length).trim();
      }
    }
    return clean;
  }

  Future<void> _copyScript() async {
    await Clipboard.setData(const ClipboardData(text: _archidektExtractorScript));
    if (!mounted) return;
    setState(() {
      _isWarning = false;
      _notice =
          'Ação necessária: abra o Archidekt logado, aperte F12 → Console, cole (Ctrl+V) e dê Enter. Depois volte aqui e clique em "Colar e Conectar".';
    });
  }

  Future<void> _pasteAndConnect() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final raw = data?.text ?? '';
    final clean = _sanitizeKey(raw);
    if (clean.isEmpty || clean.contains('document.cookie')) {
      setState(() {
        _isWarning = true;
        _notice =
            'Nenhuma chave encontrada na área de transferência. Execute o script no Console do Archidekt (ou copie o valor após "Authorization: JWT " na aba Rede) e tente novamente.';
      });
      return;
    }
    _keyCtrl.text = clean;
    Navigator.of(context).pop((
      username: _userCtrl.text.trim(),
      accessKey: clean,
      password: '',
    ));
  }

  void _submitManual() {
    if (_useLogin) {
      final username = _userCtrl.text.trim();
      final password = _passwordCtrl.text;
      if (username.isEmpty || password.isEmpty) {
        setState(() {
          _isWarning = true;
          _notice = 'Informe seu e-mail ou usuário e senha do Archidekt.';
        });
        return;
      }
      Navigator.of(context).pop((
        username: username,
        accessKey: '',
        password: password,
      ));
      return;
    }
    final clean = _sanitizeKey(_keyCtrl.text);
    if (clean.isEmpty) {
      setState(() {
        _isWarning = true;
        _notice = 'Cole a chave de sessão do Archidekt para continuar.';
      });
      return;
    }
    Navigator.of(context).pop((
      username: _userCtrl.text.trim(),
      accessKey: clean,
      password: '',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Conectar Archidekt'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(
                  value: true,
                  label: Text('Login'),
                  icon: Icon(Icons.login, size: 16),
                ),
                ButtonSegment<bool>(
                  value: false,
                  label: Text('Chave de sessão'),
                  icon: Icon(Icons.key, size: 16),
                ),
              ],
              selected: {_useLogin},
              onSelectionChanged: (sel) {
                if (sel.isEmpty) return;
                setState(() {
                  _useLogin = sel.first;
                  _notice = null;
                });
              },
            ),
            const SizedBox(height: 12),
            if (_useLogin) ...[
              Text(
                'Entre com seu e-mail ou usuário e senha do Archidekt. A senha é usada apenas uma vez para autenticar e não fica salva no servidor.',
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _userCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'E-mail ou usuário do Archidekt',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _passwordCtrl,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitManual(),
                decoration: const InputDecoration(
                  labelText: 'Senha do Archidekt',
                ),
              ),
            ] else ...[
              Text(
                'Use o assistente abaixo para copiar a chave da sua sessão no Archidekt sem digitar sua senha aqui:',
                style: text.bodySmall?.copyWith(color: AppTheme.muted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _copyScript,
                    icon: const Icon(Icons.code, size: 18),
                    label: const Text('1. Copiar script rápido'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _pasteAndConnect,
                    icon: const Icon(Icons.content_paste_go, size: 18),
                    label: const Text('2. Colar e Conectar'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _userCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Usuário do Archidekt (opcional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitManual(),
                decoration: const InputDecoration(
                  labelText: 'Chave de sessão do Archidekt',
                ),
              ),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (_isWarning ? colors.errorContainer : colors.primaryContainer)
                      .withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (_isWarning ? colors.error : colors.primary)
                        .withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  _notice!,
                  style: text.bodySmall?.copyWith(color: colors.onSurface),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submitManual,
          child: const Text('Conectar'),
        ),
      ],
    );
  }
}
