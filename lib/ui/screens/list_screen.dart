import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart' show hasMark;
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show ensureFolderOpen;
import '../theme.dart';
import '../navigation.dart';
import '../widgets/node_grid.dart';

enum ListKind { allNotes, favorites, type, template, mark }

/// Flat views across all folders: all notes, favourites, accounts, people.
class ListScreen extends StatelessWidget {
  final ListKind kind;
  final NodeType? type;
  final String? template;

  /// For [ListKind.mark]: characters with this mark ("Вайфу").
  final String? mark;
  const ListScreen({
    super.key,
    required this.kind,
    this.type,
    this.template,
    this.mark,
  });

  /// Which notes belong here (also those still behind a password).
  bool _fits(Node n) => switch (kind) {
    ListKind.allNotes => true,
    ListKind.favorites => n.starred,
    ListKind.type => n.type == type,
    ListKind.template =>
      n.type == NodeType.note && n.data['template'] == template,
    ListKind.mark => hasMark(n, mark ?? ''),
  };

  String get title => switch (kind) {
    ListKind.allNotes => 'Все заметки',
    ListKind.favorites => 'Избранное',
    ListKind.type => type == NodeType.account ? 'Учётки' : 'Люди',
    ListKind.mark => mark ?? '',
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
            ListKind.template || ListKind.mark =>
              vault.allNotes().where(_fits).toList()
                ..sort((a, b) => a.displayTitle.compareTo(b.displayTitle)),
          };
          final locked = vault.lockedMatches(_fits);
          final secret =
              type == NodeType.account ||
              template == 'card' ||
              template == 'doc' ||
              template == 'wifi';
          return SecureZone(
            active: secret,
            child: Column(
              children: [
                if (locked.isNotEmpty) _lockedBar(context, locked),
                Expanded(
                  child: NodeGrid(
                    nodes: nodes,
                    onTap: (n) => openNode(context, n),
                    onLongPress: (n) => showItemActions(context, n),
                    empty: locked.isNotEmpty
                        ? 'Всё — в закрытых папках. Нажмите на папку выше.'
                        : kind == ListKind.favorites
                        ? 'Здесь появятся элементы со звёздочкой'
                        : 'Пока ничего нет',
                  ),
                ),
              ],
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

  /// "🔒 В закрытых папках: Секреты (3)": names stay hidden until opened.
  Widget _lockedBar(BuildContext context, Map<Node, List<Node>> locked) {
    final vault = context.vault;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          Icon(Icons.lock, size: 18, color: NColors.textDim),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final MapEntry(key: folder, value: notes)
                      in locked.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        key: Key('lockedIn_${folder.id}'),
                        avatar: const Icon(Icons.lock_open, size: 16),
                        label: Text('${folder.displayTitle} (${notes.length})'),
                        onPressed: () async {
                          // The note needing the fewest passwords: its
                          // folders are asked for one after another.
                          final n = notes.reduce(
                            (a, b) =>
                                vault
                                        .path(a.parentId)
                                        .where(vault.needsUnlock)
                                        .length <=
                                    vault
                                        .path(b.parentId)
                                        .where(vault.needsUnlock)
                                        .length
                                ? a
                                : b,
                          );
                          final parent = vault.get(n.parentId);
                          if (parent == null) return;
                          await ensureFolderOpen(context, vault, parent);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
