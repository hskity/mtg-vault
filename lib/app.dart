import 'package:flutter/material.dart';

import 'core/app_theme.dart';
import 'features/home/home_screen.dart';
import 'data/collection_store.dart';
import 'data/scryfall_client.dart';

class MtgVaultApp extends StatelessWidget {
  const MtgVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MTG Vault',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const _AppStartup(),
    );
  }
}

class _AppStartup extends StatefulWidget {
  const _AppStartup();
  @override
  State<_AppStartup> createState() => _AppStartupState();
}

class _AppStartupState extends State<_AppStartup> {
  CollectionStore? _store;
  ScryfallClient? _api;
  String? _error;
  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final store = await CollectionStore.open();
      if (!mounted) {
        await store.close();
        return;
      }
      setState(() {
        _store = store;
        _api = ScryfallClient(cache: store);
      });
    } catch (error) {
      if (mounted)
        setState(() => _error = 'Não foi possível abrir a coleção: $error');
    }
  }

  @override
  void dispose() {
    _api?.close();
    _store?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _store != null
      ? HomeScreen(store: _store!, api: _api!)
      : Scaffold(
          body: Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!),
                        TextButton(
                          onPressed: _open,
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    ),
                  ),
          ),
        );
}
