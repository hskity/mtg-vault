import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/scan_gate.dart';

void main() {
  test('Exige duas observações estáveis antes de processar', () {
    final gate = ScanGate();
    expect(gate.observe('a'), false);
    expect(gate.observe('a'), true);
  });
  test('Mantém bloqueio apesar de score, chave ou OCR oscilarem', () {
    final gate = ScanGate()..lock('a:exact', identities: ['print-a']);
    for (var i = 0; i < 5; i++) {
      expect(gate.observe('a:fallback', identities: ['print-a']), false);
    }
    gate.inconclusive();
    expect(gate.observe('a:exact', identities: ['print-a']), false);
    expect(
      gate.observe('ambiguous', identities: ['print-a', 'print-b']),
      false,
    );
  });
  test('Impressão diferente deve ficar estável e pode ser processada', () {
    final gate = ScanGate()..lock('a', identities: ['print-a']);
    expect(gate.observe('b', identities: ['print-b']), false);
    expect(gate.observe('c', identities: ['print-c']), false);
    expect(gate.observe('b', identities: ['print-b']), false);
    expect(gate.observe('b', identities: ['print-b']), true);
    gate.lock('b', identities: ['print-b']);
    expect(gate.observe('b', identities: ['print-b']), false);
  });
  test('Próxima carta libera outra cópia da mesma impressão', () {
    final gate = ScanGate()..lock('a', identities: ['print-a']);
    gate.nextCard();
    expect(gate.observe('a', identities: ['print-a']), false);
    expect(gate.observe('a', identities: ['print-a']), true);
  });
}
