import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../widgets/node_grid.dart';

enum ListKind { allNotes, favorites, type, template }

/// Flat views across all folders: all notes, favourites, accounts, people.
class ListScreen extends StatelessWidget {
  final ListKind kind;
  final NodeType? type;
  final String? template;
  const ListScreen({super.key, required this.kind, this.type, this.template});

  String get title => switch (kind) {
    ListKind.allNotes => 'Все заметки',
    ListKind.favorites => 'Избранное',
    ListKind.type => type == NodeType.account ? 'Учётки' : 'Люди',
    ListKind.template => switch (template) {
      'card' => 'Карты',
      'doc' => 'Документы',
      'med' => 'Лекарства',
      'title' => 'Тайтлы',
      'character' => 'Персонажи',
      'recipe' => 'Рецепты',
      'place' => 'Места',
      'top' => 'Топы',
      'wifi' => 'Wi‑Fi',
      'car' => 'Авто',
      'workout' => 'Тренировки',
      _ => templateById(template)?.name ?? '',
    },
  };

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListenableBuilder(
        listenable: vault,
        builder: (context, _) {
          final nodes = switch (kind) {
            ListKind.allNotes => vault.allNotes(),
            ListKind.favorites => vault.favorites(),
            ListKind.type => vault.byType(type!),
            ListKind.template =>
              vault
                  .byType(NodeType.note)
                  .where((n) => n.data['template'] == template)
                  .toList(),
          };
          final secret =
              type == NodeType.account ||
              template == 'card' ||
              template == 'doc' ||
              template == 'wifi';
          return SecureZone(
            active: secret,
            child: NodeGrid(
              nodes: nodes,
              onTap: (n) => openNode(context, n),
              onLongPress: (n) => showItemActions(context, n),
              empty: kind == ListKind.favorites
                  ? 'Здесь появятся элементы со звёздочкой'
                  : 'Пока ничего нет',
            ),
          );
        },
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: kind == ListKind.type || kind == ListKind.template
          ? FloatingActionButton(
              onPressed: () => createAndOpen(
                context,
                type ?? NodeType.note,
                null,
                template: template,
              ),
              child: const Icon(Icons.add, size: 36),
            )
          : null,
    );
  }
}
