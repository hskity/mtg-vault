import 'dart:convert';
import 'dart:typed_data';

import 'card_print.dart';
import 'collection_card.dart';

enum ScanPendingReason { unidentified, edition, inferred, reprints, finish }

extension ScanPendingLabel on ScanPendingReason {
  String get label => switch (this) {
    ScanPendingReason.unidentified => 'Carta não identificada',
    ScanPendingReason.edition => 'Edição não identificada: escolha a impressão',
    ScanPendingReason.inferred => 'Impressão sugerida: confirme a edição',
    ScanPendingReason.reprints => 'Verificação de reimpressões pendente',
    ScanPendingReason.finish =>
      'Acabamento incompatível com a impressão escolhida',
  };
}

/// Uma leitura física pendente; só entra na coleção após a revisão da sessão.
class ScanDraft {
  ScanDraft({
    required this.id,
    required this.candidates,
    required this.date,
    required this.identity,
    this.selected,
    this.language = 'und',
    this.recognizedName,
    this.printedTitle,
    this.languageSource = 'default_en',
    this.printChoiceBasis,
    this.foil = false,
    this.etched = false,
    this.photo,
    this.inferred = false,
    this.needsPrintCheck = false,
    this.condition = CardCondition.unspecified,
  });
  final String id;
  final List<CardPrint> candidates;
  final DateTime date;
  final List<String> identity;
  final Uint8List? photo;
  final String? recognizedName, printedTitle;
  String languageSource;
  bool inferred, needsPrintCheck;
  String? printChoiceBasis;
  CardPrint? selected;
  String language;
  bool foil, etched;
  CardCondition condition;
  bool get unresolved => selected == null;
  ScanDraft duplicate(String newId) => ScanDraft(
    id: newId,
    candidates: List.of(candidates),
    date: DateTime.now(),
    identity: List.of(identity),
    selected: selected,
    language: language,
    foil: foil,
    etched: etched,
    condition: condition,
    photo: photo,
    recognizedName: recognizedName,
    printedTitle: printedTitle,
    languageSource: languageSource,
    printChoiceBasis: printChoiceBasis,
    inferred: inferred,
    needsPrintCheck: needsPrintCheck,
  );
  CardFinish get finish => !foil
      ? CardFinish.nonfoil
      : etched
      ? CardFinish.etched
      : CardFinish.foil;
  bool get finishValid =>
      selected != null && selected!.finishes.contains(finish.name);
  List<ScanPendingReason> get pendingReasons => [
    if (selected == null)
      candidates.isEmpty
          ? ScanPendingReason.unidentified
          : ScanPendingReason.edition,
    if (selected != null && inferred) ScanPendingReason.inferred,
    if (needsPrintCheck) ScanPendingReason.reprints,
    if (selected != null && !finishValid) ScanPendingReason.finish,
  ];
  bool get ready => pendingReasons.isEmpty;
  CollectionCard toCollection() {
    if (!ready)
      throw StateError('Confira edição e acabamento das leituras pendentes.');
    return selected!.toCollection(
      finish: finish,
      dateAdded: date,
      language: language,
      condition: condition,
    );
  }

  Map<String, Object?> toRow() => {
    'id': id,
    'photo': photo,
    'body': jsonEncode({
      'candidates': candidates.map((c) => c.raw).toList(),
      'selected': selected?.raw,
      'date': date.toIso8601String(),
      'identity': identity,
      'language': language,
      'recognized_name': recognizedName,
      'printed_title': printedTitle,
      'language_source': languageSource,
      'print_choice_basis': printChoiceBasis,
      'foil': foil,
      'etched': etched,
      'inferred': inferred,
      'needs_print_check': needsPrintCheck,
      'condition': condition.name,
    }),
  };
  factory ScanDraft.fromRow(Map<String, Object?> row) {
    final data = jsonDecode(row['body'] as String) as Map<String, dynamic>;
    return ScanDraft(
      id: row['id'] as String,
      candidates: (data['candidates'] as List)
          .map((c) => CardPrint(Map<String, dynamic>.from(c as Map)))
          .toList(),
      selected: data['selected'] == null
          ? null
          : CardPrint(Map<String, dynamic>.from(data['selected'] as Map)),
      date: DateTime.parse(data['date'] as String),
      identity: (data['identity'] as List).cast<String>(),
      language: data['language'] as String,
      recognizedName: data['recognized_name'] as String?,
      printedTitle: data['printed_title'] as String?,
      languageSource: data['language_source'] as String? ?? 'legacy',
      printChoiceBasis: data['print_choice_basis'] as String?,
      foil: data['foil'] as bool,
      etched: data['etched'] as bool,
      inferred: data['inferred'] == true,
      needsPrintCheck: data['needs_print_check'] == true,
      condition: CardCondition.values.firstWhere(
        (c) => c.name == data['condition'],
        orElse: () => CardCondition.unspecified,
      ),
      photo: row['photo'] as Uint8List?,
    );
  }
}
