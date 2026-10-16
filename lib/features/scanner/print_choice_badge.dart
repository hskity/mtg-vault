import 'package:flutter/material.dart';

class PrintChoiceBadge extends StatelessWidget {
  const PrintChoiceBadge({
    super.key,
    required this.basis,
    this.needsReview = false,
  });
  final String? basis;
  final bool needsReview;
  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (basis) {
      'exact_footer' when needsReview => (
        Icons.help_outline,
        'Rodapé lido · edição ainda em revisão',
      ),
      'exact_footer' => (Icons.verified_outlined, 'Edição confirmada · rodapé'),
      'unique_catalogue' => (
        Icons.info_outline,
        'Única no catálogo · não lida no rodapé',
      ),
      'standard_assumed' => (
        Icons.help_outline,
        'Impressão básica assumida · edição física não lida',
      ),
      'manual' => (Icons.person_outline, 'Edição escolhida por você'),
      _ => (Icons.help_outline, 'Edição sugerida · confira a impressão'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
