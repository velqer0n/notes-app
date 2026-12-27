import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_icon.dart' show ItemIcon;

/// Every folder as a tree: open any of them in one tap, however deep.
class FoldersScreen extends StatefulWidget {
  const FoldersScreen({super.key});

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> {
  final _open = <String>{};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    List<Node> folders(String? parent) => [
      for (final n in vault.children(parent))
        if (n.isFolder) n,
    ];
    final rows = <Widget>[];
    void add(Node f, int depth) {
      final kids = vault.isBehindLock(f) || vault.needsUnlock(f)
          ? const <Node>[]
          : folders(f.id);
      final open = _open.contains(f.id);
      rows.add(
        _Row(
          node: f,
          depth: depth,
          count: vault.childCount(f.id),
          hasKids: kids.isNotEmpty,
          open: open,
          onToggle: () =>
              setState(() => open ? _open.remove(f.id) : _open.add(f.id)),
        ),
      );
      if (open) {
        for (final k in kids) {
          add(k, depth + 1);
        }
      }
    }

    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      for (final f in folders(null)) {
        add(f, 0);
      }
    } else {
      final found =
          vault.all
              .where(
                (n) =>
                    n.isFolder &&
                    !n.isTrashed &&
                    !vault.isHidden(n) &&
                    !vault.isBehindLock(n) &&
                    n.displayTitle.toLowerCase().contains(q),
              )
              .toList()
            ..sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
      for (final f in found) {
        final where = vault
            .path(f.parentId)
            .map((p) => p.displayTitle)
            .join(' › ');
        rows.add(
          _Row(
            node: f,
            depth: 0,
            count: vault.childCount(f.id),
            sub: where.isEmpty ? 'Главная' : where,
          ),
        );
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Папки')),
      body: ListView(
        key: const Key('foldersList'),
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const Key('foldersSearch'),
              decoration: const InputDecoration(
                hintText: 'Найти папку',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          ListTile(
            key: const Key('folderHome'),
            leading: const Icon(Icons.home, color: NColors.yellow),
            title: const Text('Главная'),
            onTap: () => goToFolder(context, null),
          ),
          ...rows,
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                q.isEmpty ? 'Папок пока нет' : 'Ничего не нашлось',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final Node node;
  final int depth;
  final int count;
  final bool hasKids;
  final bool open;
  final VoidCallback? onToggle;
  final String? sub;
  const _Row({
    required this.node,
    required this.depth,
    required this.count,
    this.hasKids = false,
    this.open = false,
    this.onToggle,
    this.sub,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final locked = vault.needsUnlock(node);
    return InkWell(
      key: Key('folderRow_${node.id}'),
      onTap: () => openNode(context, node),
      onLongPress: () => showItemActions(context, node),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12.0 + depth * 22, 6, 4, 6),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: ItemIcon(node: node, size: 36, locked: locked),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(node.displayTitle, overflow: TextOverflow.ellipsis),
                  Text(
                    [?sub, if (locked) 'с паролем' else '$count'].join(' · '),
                    style: TextStyle(color: NColors.textDim, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (hasKids)
              IconButton(
                key: Key('folderToggle_${node.id}'),
                icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                onPressed: onToggle,
              )
            else
              const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }
}
