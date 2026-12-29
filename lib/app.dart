import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'core/app_theme.dart';
import 'data/collection_store.dart';
import 'data/scryfall_client.dart';
import 'data/trade_client.dart';
import 'domain/trade_models.dart';
import 'features/home/home_screen.dart';
import 'features/life_counter/companion_models.dart';
import 'features/life_counter/life_counter_screen.dart';
import 'features/trades/public_trade_binder_screen.dart';

class MtgVaultApp extends StatelessWidget {
  const MtgVaultApp({
    super.key,
    this.initialUri,
    this.openStore,
    this.syncHttpClient,
  });

  final Uri? initialUri;
  final Future<CollectionStore> Function()? openStore;
  final http.Client? syncHttpClient;

  static RoomQrPayload? startupRoomPayloadFromUri(Uri uri) {
    final qp = uri.queryParameters;
    final room = qp['room']?.trim() ?? '';
    final code = qp['code']?.trim() ?? '';
    if (room.isEmpty && code.isEmpty) return null;
    return RoomQrCodec.tryParse(uri.toString());
  }

  static TradeLinkPayload? startupTradePayloadFromUri(Uri uri) =>
      TradeClient.parseTradeUri(uri);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MTG Vault',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      scrollBehavior: const _VaultScrollBehavior(),
      home: _AppStartup(
        initialUri: initialUri,
        openStore: openStore,
        syncHttpClient: syncHttpClient,
      ),
    );
  }
}

class _VaultScrollBehavior extends MaterialScrollBehavior {
  const _VaultScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

class _AppStartup extends StatefulWidget {
  const _AppStartup({
    this.initialUri,
    this.openStore,
    this.syncHttpClient,
  });

  final Uri? initialUri;
  final Future<CollectionStore> Function()? openStore;
  final http.Client? syncHttpClient;

  @override
  State<_AppStartup> createState() => _AppStartupState();
}

class _AppStartupState extends State<_AppStartup> {
  CollectionStore? _store;
  ScryfallClient? _api;
  String? _error;
  bool _pushedInitialRoom = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  RoomQrPayload? _resolveStartupRoomPayload() {
    final uri = widget.initialUri ?? (kIsWeb ? Uri.base : null);
    if (uri == null) return null;
    return MtgVaultApp.startupRoomPayloadFromUri(uri);
  }

  TradeLinkPayload? _resolveStartupTradePayload() {
    final uri = widget.initialUri ?? (kIsWeb ? Uri.base : null);
    if (uri == null) return null;
    return MtgVaultApp.startupTradePayloadFromUri(uri);
  }

  Future<void> _open() async {
    setState(() => _error = null);
    try {
      final store = await (widget.openStore ?? CollectionStore.open)();
      if (!mounted) {
        await store.close();
        return;
      }
      setState(() {
        _store = store;
        _api = ScryfallClient(cache: store);
      });
      final startupPayload = _resolveStartupRoomPayload();
      final startupTrade = startupPayload == null
          ? _resolveStartupTradePayload()
          : null;
      if (startupPayload != null && !_pushedInitialRoom) {
        _pushedInitialRoom = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _store == null || _api == null) return;
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => LifeCounterScreen(
                  store: _store!,
                  api: _api!,
                  syncHttpClient: widget.syncHttpClient,
                  initialRoomPayload: startupPayload,
                ),
              ),
            ),
          );
        });
      } else if (startupTrade != null && !_pushedInitialRoom) {
        _pushedInitialRoom = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _store == null) return;
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PublicTradeBinderScreen(
                  store: _store!,
                  shareCode: startupTrade.code,
                  serverUrl: startupTrade.serverUrl,
                  httpClient: widget.syncHttpClient,
                ),
              ),
            ),
          );
        });
      }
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
