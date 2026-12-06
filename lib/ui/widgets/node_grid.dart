import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'item_tile.dart';

class NodeGrid extends StatelessWidget {
  final List<Node> nodes;
  final Widget? leading;
  final Set<String> selected;
  final void Function(Node) onTap;
  final void Function(Node)? onLongPress;
  final String empty;

  /// Rows with details instead of the icon grid.
  final bool asList;

  const NodeGrid({
    this.asList = false,
    super.key,
    required this.nodes,
    required this.onTap,
    this.onLongPress,
    this.leading,
    this.selected = const {},
    this.empty = 'Пусто',
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final columns = vault.settings.gridColumns;
    final extra = leading == null ? 0 : 1;
    if (nodes.isEmpty && leading == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            empty,
            textAlign: TextAlign.center,
            style: const TextStyle(color: NColors.textDim),
          ),
        ),
      );
    }
    if (asList) {
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 96),
        itemCount: nodes.length + extra,
        itemBuilder: (c, i) {
          if (i < extra) return leading!;
          final n = nodes[i - extra];
          return ItemRow(
            key: ValueKey(n.id),
            node: n,
            vault: vault,
            selected: selected.contains(n.id),
            onTap: () => onTap(n),
            onLongPress: onLongPress == null ? null : () => onLongPress!(n),
          );
        },
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        childAspectRatio: 0.8,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: nodes.length + extra,
      itemBuilder: (c, i) {
        if (i < extra) return leading!;
        final n = nodes[i - extra];
        return ItemTile(
          key: ValueKey(n.id),
          node: n,
          vault: vault,
          selected: selected.contains(n.id),
          onTap: () => onTap(n),
          onLongPress: onLongPress == null ? null : () => onLongPress!(n),
        );
      },
    );
  }
}
