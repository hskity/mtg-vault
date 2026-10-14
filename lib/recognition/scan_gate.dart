/// Bloqueia a mesma leitura até outra impressão ficar estável ou liberação explícita.
/// Falha de OCR não comprova que a carta foi retirada e NÃO libera o bloqueio.
class ScanGate {
  String? _pending;
  String? _locked;
  Set<String> _lockedIds = {};
  int _observations = 0;

  bool observe(String key, {Iterable<String> identities = const []}) {
    if (key.isEmpty || key == _locked || identities.any(_lockedIds.contains)) {
      _pending = null;
      _observations = 0;
      return false;
    }
    if (key != _pending) {
      _pending = key;
      _observations = 1;
      return false;
    }
    _observations++;
    return _observations >= 2;
  }

  void lock(String key, {Iterable<String> identities = const []}) {
    _locked = key;
    _lockedIds = identities.toSet();
    _pending = null;
    _observations = 0;
  }

  void inconclusive() {
    _pending = null;
    _observations = 0;
  }

  void nextCard() {
    _locked = null;
    _lockedIds.clear();
    inconclusive();
  }
}
