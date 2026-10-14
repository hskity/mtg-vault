import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../domain/named_collection.dart';
import '../shared/card_widgets.dart';

Future<NamedCollection?> createNamedCollection(
  BuildContext context,
  CollectionStore store,
) async {
  final name = TextEditingController();
  String? error;
  bool busy = false;
  final result = await showDialog<NamedCollection>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: const Text('Nova coleção'),
          content: TextField(
            controller: name,
            enabled: !busy,
            autofocus: true,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: 'Nome da coleção',
              errorText: error,
            ),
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
                        final created = await store.createCollection(name.text);
                        if (context.mounted) Navigator.pop(context, created);
                      } catch (_) {
                        if (context.mounted)
                          update(() {
                            busy = false;
                            error = 'Não foi possível criar. Tente novamente.';
                          });
                      }
                    },
              child: const Text('Criar'),
            ),
          ],
        ),
      ),
    ),
  );
  // The route's exit animation may still use the text field controller.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  name.dispose();
  return result;
}

Future<NamedCollection?> chooseCollection(
  BuildContext context,
  CollectionStore store,
) async {
  List<NamedCollection> collections;
  try {
    collections = await store.collections();
  } catch (_) {
    if (context.mounted)
      showError(
        context,
        'Não foi possível carregar as coleções. Tente novamente.',
      );
    return null;
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<NamedCollection>(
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
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Em qual coleção deseja salvar?',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
            for (final collection in collections)
              ListTile(
                leading: const Icon(Icons.collections_bookmark_outlined),
                title: Text(collection.name),
                onTap: () => Navigator.pop(context, collection),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Criar nova coleção'),
              onTap: () async {
                final created = await createNamedCollection(context, store);
                if (created != null && context.mounted)
                  Navigator.pop(context, created);
              },
            ),
          ],
        ),
      ),
    ),
  );
}
