import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../domain/deck.dart';
import '../shared/card_widgets.dart';

Future<Deck?> createDeckDialog(
  BuildContext context,
  CollectionStore store,
) async {
  final name = TextEditingController();
  var format = DeckFormat.commander;
  String? error;
  var busy = false;

  final result = await showDialog<Deck>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: const Text('Novo Deck'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                enabled: !busy,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: 'Nome do deck',
                  errorText: error,
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<DeckFormat>(
                initialValue: format,
                decoration: const InputDecoration(labelText: 'Formato'),
                items: DeckFormat.values
                    .map(
                      (f) => DropdownMenuItem(value: f, child: Text(f.label)),
                    )
                    .toList(),
                onChanged: busy ? null : (v) => update(() => format = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (name.text.trim().isEmpty) {
                        update(() => error = 'Informe um nome.');
                        return;
                      }
                      update(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final created = await store.createDeck(
                          name: name.text.trim(),
                          format: format,
                        );
                        if (context.mounted) Navigator.pop(context, created);
                      } catch (_) {
                        if (context.mounted) {
                          update(() {
                            busy = false;
                            error = 'Não foi possível criar o deck.';
                          });
                        }
                      }
                    },
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 300));
  name.dispose();
  return result;
}

Future<Deck?> chooseOrCreateDeck(
  BuildContext context,
  CollectionStore store, {
  String title = 'Para qual deck deseja enviar?',
}) async {
  List<Deck> decks;
  try {
    decks = await store.decks();
  } catch (_) {
    if (context.mounted) {
      showError(context, 'Não foi possível carregar os decks.');
    }
    return null;
  }
  if (!context.mounted) return null;

  return showModalBottomSheet<Deck>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .75,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final deck in decks)
              ListTile(
                leading: const Icon(Icons.style_outlined),
                title: Text(deck.name),
                subtitle: Text(deck.format.label),
                onTap: () => Navigator.pop(context, deck),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Criar novo deck'),
              onTap: () async {
                final created = await createDeckDialog(context, store);
                if (created != null && context.mounted) {
                  Navigator.pop(context, created);
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}
