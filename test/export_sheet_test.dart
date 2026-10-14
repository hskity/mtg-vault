import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/features/collection/export_sheet.dart';
import 'collection_csv_test.dart' show sample;
import 'recognition_test.dart' show FakeApi;

void main() {
  testWidgets(
    'Export sends English CSV to Android picker; cancel keeps collection untouched',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = FakeApi();
      addTearDown(api.close);
      const channel = MethodChannel('br.com.henrique.mtg_vault/files');
      MethodCall? captured;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        captured = call;
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportSheet(
              cards: [sample()],
              collectionName: 'Trocas',
              api: api,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar CSV'));
      await tester.pumpAndSettle();
      expect(captured?.method, 'saveCsv');
      final args = captured!.arguments as Map;
      expect(args['name'], 'MTG_Trocas_ligaMagic.csv');
      final csv = utf8.decode((args['bytes'] as List).cast<int>());
      expect(csv, contains('Mishra, Tamer of Mak Fawa'));
      expect(csv, contains('blbro'));
      expect(find.text('Salvar CSV'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
