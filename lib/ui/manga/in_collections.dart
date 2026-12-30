import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';

/// Under what lies in an author's folder: books of many that have their
/// story. They lie elsewhere and are only opened from here.
class InCollections extends StatelessWidget {
  final List<Node> books;
  const InCollections(this.books, {super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Card(
      key: const Key('inCollections'),
      color: NColors.panel,
      margin: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        initiallyExpanded: books.length < 4,
        leading: Icon(
          Icons.collections_bookmark_outlined,
          color: context.accent,
        ),
        title: Text('В сборниках: ${books.length}'),
        children: [
          for (final n in books)
            ListTile(
              key: Key('inCollection_${n.id}'),
              dense: true,
              leading: const Icon(Icons.north_east, size: 18),
              title: Text(
                n.displayTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                v.get(n.parentId)?.displayTitle ?? 'Главная',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => unawaited(openNode(context, n)),
            ),
        ],
      ),
    );
  }
}
