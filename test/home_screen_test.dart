import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/core/app_theme.dart';
import 'package:mtg_vault/data/collection_store.dart';
import 'package:mtg_vault/data/scryfall_client.dart';
import 'package:mtg_vault/features/home/home_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  testWidgets(
    'Início cabe em tela Android e oculta scanner individual e mantém ações visíveis',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // Fontes do SDK, sem downloads adicionais; screenshot pode ser reproduzido.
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
        await tester.pumpAndSettle();
        for (final title in ['Scanner rápido', 'Minhas coleções']) {
          expect(find.text(title), findsOneWidget);
        }
        expect(find.text('Escanear carta'), findsNothing);
        expect(tester.takeException(), isNull);
        final screenshotPath = Platform.environment['MTG_HOME_SCREENSHOT'];
        if (screenshotPath != null)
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
      } finally {
        api.close();
        await tester.runAsync(store.close);
      }
    },
  );
}
