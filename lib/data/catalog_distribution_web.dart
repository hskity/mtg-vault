import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'local_catalog.dart';
import 'scryfall_client.dart';

/// Distribuição offline de pacotes está disponível apenas no app Android.
/// Na Web, carrega o catálogo embutido sem acesso ao sistema de arquivos.
class CatalogDistribution {
  CatalogDistribution(
    this.catalog, {
    this.folder,
    this.publicKey,
    http.Client? client,
  });

  final LocalCatalog catalog;
  final Object? folder;
  final String? publicKey;

  static const defaultServer = 'http://192.168.15.4:8088/biblioteca/';
  String server = defaultServer, channelVersion = '', lastWarning = '';
  int installedBytes = 0;
  bool updating = false;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    await catalog.load();
    _loaded = true;
  }

  Future<void> synchronize({
    required String address,
    required bool Function() current,
    void Function(int done, int total, int downloaded)? progress,
  }) async {
    throw UnsupportedError(
      'Atualização de pacotes offline está disponível no app Android.',
    );
  }

  Future<void> importLegacy(
    Uint8List bytes, {
    required ScryfallClient api,
    required bool Function() current,
  }) async {
    throw UnsupportedError(
      'Importação de pacotes offline está disponível no app Android.',
    );
  }
}
