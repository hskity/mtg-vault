import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/sync_client.dart';
import '../shared/card_widgets.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key, required this.store});
  final CollectionStore store;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final SyncClient _client = SyncClient(store: widget.store);
  final _server = TextEditingController(text: 'http://192.168.15.4:8090');
  final _username = TextEditingController();
  final _password = TextEditingController();
  SyncSession? _session;
  bool _loading = true;
  bool _busy = false;
  bool _registerMode = false;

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
    final session = await _client.loadSession();
    if (!mounted) return;
    setState(() {
      _session = session;
      if (session != null) {
        _server.text = session.serverUrl;
        _username.text = session.username;
      }
      _loading = false;
    });
  }

  Future<void> _submitAuth() async {
    if (_busy) return;
    if (_username.text.trim().isEmpty || _password.text.isEmpty) {
      showError(context, 'Informe usuário e senha.');
      return;
    }
    setState(() => _busy = true);
    try {
      final session = _registerMode
          ? await _client.register(
              serverUrl: _server.text,
              username: _username.text,
              password: _password.text,
            )
          : await _client.login(
              serverUrl: _server.text,
              username: _username.text,
              password: _password.text,
            );
      if (!mounted) return;
      _password.clear();
      setState(() => _session = session);
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _push() async {
    final session = _session;
    if (session == null || _busy) return;
    setState(() => _busy = true);
    try {
      final count = await _client.pushDecks(session);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$count decks enviados para sua conta.')),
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
      final count = await _client.pullDecks(session);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$count decks atualizados da sua conta.')),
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
    setState(() => _session = null);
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
                if (_session == null) ...[
                  Text(
                    _registerMode ? 'Criar conta pessoal' : 'Entrar na sua conta',
                    style: text.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Conecte-se ao seu servidor MTG Vault Sync (CasaOS) para acessar seus decks de qualquer aparelho.',
                    style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _server,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Endereço do servidor',
                      hintText: 'http://192.168.15.4:8090',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _username,
                    enabled: !_busy,
                    decoration: const InputDecoration(labelText: 'Usuário'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Senha'),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : _submitAuth,
                    child: Text(_registerMode ? 'Criar conta' : 'Entrar'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _registerMode = !_registerMode),
                    child: Text(
                      _registerMode
                          ? 'Já tenho conta — Entrar'
                          : 'Primeiro acesso — Criar conta',
                    ),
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
                          if (_session!.lastSyncMs != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Última sincronização: ${DateTime.fromMillisecondsSinceEpoch(_session!.lastSyncMs!, isUtc: true).toLocal()}',
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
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
                    label: const Text('Enviar meus decks para a nuvem'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pull,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('Baixar decks da nuvem'),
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
    );
  }
}
