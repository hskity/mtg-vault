import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/api_cache.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/features/cards/search_screen.dart';
import 'package:mtg_vault/features/home/home_screen.dart';
import 'package:mtg_vault/features/home/profile_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _loadMaterialTestFonts(WidgetTester tester) async {
  var folder = File(Platform.resolvedExecutable).parent;
  Directory? fonts;
  for (var i = 0; i < 7; i++) {
    final candidate = Directory('${folder.path}/artifacts/material_fonts');
    if (candidate.existsSync()) {
      fonts = candidate;
      break;
    }
    folder = folder.parent;
  }
  if (fonts != null) {
    await tester.runAsync(() async {
      final text = FontLoader('Roboto')
        ..addFont(
          File(
            '${fonts!.path}/Roboto-Regular.ttf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        )
        ..addFont(
          File(
            '${fonts.path}/Roboto-Bold.ttf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '${fonts.path}/MaterialIcons-Regular.otf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await text.load();
      await icons.load();
    });
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets(
    'Nova Home cabe em tela única sem scroll, oculta scanner individual e navega para Perfil',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _loadMaterialTestFonts(tester);

      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);
      final boundary = GlobalKey();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: RepaintBoundary(
              key: boundary,
              child: HomeScreen(store: store, api: api),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();

        expect(find.byType(Scrollable), findsNothing);
        for (final label in [
          'MTG Vault',
          'Scanner rápido',
          'Perfil',
          'Coleções, Decks e Histórico',
          'Contador de vida',
          'Mesa & Sala Ao Vivo',
          'Ajustes',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('Conta'), findsNothing);
        expect(find.byKey(const Key('home-account-button')), findsNothing);
        expect(find.byKey(const Key('home-settings-button')), findsOneWidget);
        expect(find.text('Escanear carta'), findsNothing);
        expect(find.byKey(const Key('home-sync-active-dot')), findsNothing);
        expect(tester.takeException(), isNull);

        final screenshotPath = Platform.environment['MTG_HOME_SCREENSHOT'];
        if (screenshotPath != null) {
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 1.5);
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            final screenshot = File(screenshotPath);
            await screenshot.parent.create(recursive: true);
            await screenshot.writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }

        await tester.tap(find.text('Perfil'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ProfileScreen), findsOneWidget);
        expect(find.text('Minhas coleções'), findsOneWidget);
        expect(find.text('Meus decks'), findsOneWidget);
        expect(find.text('Histórico de partidas'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Home não sofre overflow em 360x740 e 320x568 e exibe indicador verde com sessão Sync ativa',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      await tester.runAsync(
        () => store.writeCache(
          'mtg-local:sync_session',
          CacheEntry(
            jsonEncode({
              'server_url': 'http://192.168.15.4:8090',
              'username': 'skity',
              'token': 'tok-123',
            }),
            DateTime.utc(2099),
          ),
        ),
      );
      final api = ScryfallClient(cache: store);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        for (final size in const [
          Size(360, 740),
          Size(320, 568),
          Size(320, 480),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pumpAndSettle();

          expect(find.text('Scanner rápido'), findsOneWidget);
          expect(find.text('Perfil'), findsOneWidget);
          expect(find.text('Contador de vida'), findsOneWidget);
          expect(find.text('Conta'), findsNothing);
          expect(find.byKey(const Key('home-settings-button')), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const Key('home-settings-button')),
              matching: find.byKey(const Key('home-sync-active-dot')),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }

        await tester.tap(find.byKey(const Key('home-settings-button')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Configurações'), findsOneWidget);
        expect(find.text('Conectado como skity'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );

  testWidgets(
    'Modo Web oculta Scanner rápido, exibe Buscar carta, propaga isWebOverride para Ajustes e cabe sem overflow',
    (tester) async {
      final store = (await tester.runAsync(
        () => CollectionStore.open(databasePath: inMemoryDatabasePath),
      ))!;
      final api = ScryfallClient(cache: store);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      try {
        for (final size in const [
          Size(390, 844),
          Size(360, 740),
          Size(320, 568),
          Size(320, 480),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.dark,
              home: HomeScreen(store: store, api: api, isWebOverride: true),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pumpAndSettle();

          expect(find.byType(Scrollable), findsNothing);
          expect(find.text('Scanner rápido'), findsNothing);
          expect(find.byKey(const Key('home-hero-scanner-card')), findsNothing);
          expect(find.byKey(const Key('home-hero-search-card')), findsOneWidget);
          expect(find.text('Buscar carta'), findsOneWidget);
          expect(find.text('Perfil'), findsOneWidget);
          expect(find.text('Contador de vida'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        // Tocar em Ajustes no modo Web abre SettingsScreen sem Preferências do Scanner
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('home-settings-button')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Configurações'), findsOneWidget);
        expect(find.text('Preferências do Scanner'), findsNothing);
        expect(find.text('Conta & Sincronização'), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();

        // Tocar no card principal Web abre SearchScreen
        await tester.tap(find.byKey(const Key('home-hero-search-card')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(find.text('Buscar carta e edição'), findsOneWidget);
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
