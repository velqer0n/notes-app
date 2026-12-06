import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../widgets/node_grid.dart';

enum ListKind { allNotes, favorites, type }

/// Flat views across all folders: all notes, favourites, accounts, people.
class ListScreen extends StatelessWidget {
  final ListKind kind;
  final NodeType? type;
  const ListScreen({super.key, required this.kind, this.type});

  String get title => switch (kind) {
        ListKind.allNotes => 'Все заметки',
        ListKind.favorites => 'Избранное',
        ListKind.type => type == NodeType.account ? 'Учётки' : 'Люди',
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
          };
          return NodeGrid(
            nodes: nodes,
            onTap: (n) => openNode(context, n),
            onLongPress: (n) => showItemActions(context, n),
            empty: kind == ListKind.favorites
                ? 'Здесь появятся элементы со звёздочкой'
                : 'Пока ничего нет',
          );
        },
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: kind == ListKind.type
          ? FloatingActionButton(
              onPressed: () => createAndOpen(context, type!, null),
              child: const Icon(Icons.add, size: 36),
            )
          : null,
    );
  }
}
