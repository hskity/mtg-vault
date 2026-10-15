import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/print_resolver.dart';
import 'package:mtg_vault/recognition/scan_profile.dart';
import 'recognition_test.dart' show FakeApi, reading;

void main() {
  test(
    'Rápido e Equilibrado aceitam rodapé exato sem criar pendência de reimpressões',
    () async {
      final api = FakeApi(reprints: true);
      final fast = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.fast);
      expect(fast.candidates, hasLength(1));
      expect(fast.exactEvidence, true);
      expect(fast.deferredPrintCheck, false);
      expect(fast.standardAssumed, false);
      final balanced = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.balanced);
      expect(balanced.candidates, hasLength(1));
      expect(balanced.deferredPrintCheck, false);
      expect(balanced.exactEvidence, true);
      api.close();
    },
  );
  test(
    'Rigoroso mantém ambiguidade para revisão; evidência suficiente termina cedo',
    () async {
      final api = FakeApi(reprints: true);
      final strict = await PrintResolver(
        api,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.rigorous);
      expect(strict.suggestedPrint, isNull);
      api.close();
      final exact = FakeApi();
      final result = await PrintResolver(
        exact,
      ).resolve(reading('C 149 M11 EN'), profile: ScanProfile.rigorous);
      expect(result.exactEvidence, true);
      expect(result.suggestedPrint, isNotNull);
      exact.close();
    },
  );
  test('Modos ajustam esforço e limite, sem atrasos programados', () {
    expect(ScanProfile.fast.enhanceFooter, false);
    expect(ScanProfile.balanced.enhanceFooter, true);
    expect(ScanProfile.rigorous.requireStrongEvidence, true);
    expect(ScanProfile.values.map((p) => p.deadline.inSeconds), [12, 20, 25]);
  });
}
