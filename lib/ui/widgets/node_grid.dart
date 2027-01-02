import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'drag_drop.dart';
import 'item_tile.dart';
import 'pinch.dart';
import 'spoiler_veil.dart';
import 'up_button.dart';

class NodeGrid extends StatelessWidget {
  final List<Node> nodes;
  final Widget? leading;
  final Set<String> selected;
  final void Function(Node) onTap;
  final void Function(Node)? onLongPress;
  final String empty;

  /// Rows with details instead of the icon grid.
  final bool asList;

  /// Drag and drop: hold an item and drop it on a folder (move) or on
  /// another note. Off when null.
  final void Function(DragIds ids, String? folderId)? onDropInto;
  final void Function(DragIds ids, Node note)? onDropOnNote;

  /// What a drag of [Node] carries (default: just that item).
  final DragIds Function(Node)? dragIds;

  /// Scrolled together with the items, above and under them.
  final List<Widget> before, after;

  const NodeGrid({
    this.before = const [],
    this.after = const [],
    this.asList = false,
    this.onDropInto,
    this.onDropOnNote,
    this.dragIds,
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
    final extra = leading == null ? 0 : 1;
    final alone = before.isEmpty && after.isEmpty;
    final nothing = Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          empty,
          textAlign: TextAlign.center,
          style: TextStyle(color: NColors.textDim),
        ),
      ),
    );
    if (nodes.isEmpty && leading == null && alone) return nothing;
    Widget item(BuildContext c, int i) {
      if (i < extra) return leading!;
      final n = nodes[i - extra];
      return _dnd(
        context,
        n,
        (hold) => SpoilerVeil(
          node: n,
          child: asList
              ? ItemRow(
                  key: ValueKey(n.id),
                  node: n,
                  vault: vault,
                  selected: selected.contains(n.id),
                  onTap: () => onTap(n),
                  onLongPress: hold,
                )
              : ItemTile(
                  key: ValueKey(n.id),
                  node: n,
                  vault: vault,
                  selected: selected.contains(n.id),
                  onTap: () => onTap(n),
                  onLongPress: hold,
                ),
        ),
        radius: asList ? 0 : 6,
      );
    }

    final count = nodes.length + extra;
    Widget list(int columns, bool pinching) {
      final cells = SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        childAspectRatio: 0.8,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      );
      // Two fingers change the columns, not scroll.
      final physics = pinching ? const NeverScrollableScrollPhysics() : null;
      if (alone) {
        return asList
            ? ListView.builder(
                padding: const EdgeInsets.fromLTRB(0, 4, 0, 96),
                itemCount: count,
                itemBuilder: item,
              )
            : GridView.builder(
                physics: physics,
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                gridDelegate: cells,
                itemCount: count,
                itemBuilder: item,
              );
      }
      return CustomScrollView(
        physics: physics,
        slivers: [
          for (final w in before) SliverToBoxAdapter(child: w),
          if (count == 0)
            SliverToBoxAdapter(child: nothing)
          else if (asList)
            SliverPadding(
              padding: const EdgeInsets.only(top: 4),
              sliver: SliverList.builder(itemCount: count, itemBuilder: item),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              sliver: SliverGrid.builder(
                gridDelegate: cells,
                itemCount: count,
                itemBuilder: item,
              ),
            ),
          for (final w in after) SliverToBoxAdapter(child: w),
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      );
    }

    final app = context.app;
    return UpButton(
      child: asList
          ? list(1, false)
          : PinchColumns(
              columns: vault.settings.gridColumns.clamp(3, 5),
              least: 3,
              most: 5,
              onSet: (c) => app.updateSettings(
                app.vault.settings.copyWith(gridColumns: c),
              ),
              builder: (_, c, pinching) => list(c, pinching),
            ),
    );
  }

  /// Wraps an item for drag and drop. [build] gets the long-press handler
  /// the item itself should use (none while dragging handles it).
  Widget _dnd(
    BuildContext context,
    Node n,
    Widget Function(VoidCallback? hold) build, {
    double radius = 6,
  }) {
    final hold = onLongPress == null ? null : () => onLongPress!(n);
    final intoFolder = onDropInto;
    final ontoNote = onDropOnNote;
    if (intoFolder == null && ontoNote == null) return build(hold);
    final v = context.vault;
    final target = DragTarget<DragIds>(
      onWillAcceptWithDetails: (d) => n.isFolder
          ? intoFolder != null && canDropInto(v, d.data, n.id)
          : ontoNote != null && canDropOnNote(v, d.data, n),
      onAcceptWithDetails: (d) =>
          n.isFolder ? intoFolder!(d.data, n.id) : ontoNote!(d.data, n),
      builder: (c, candidates, _) => DropHighlight(
        active: candidates.isNotEmpty,
        radius: radius,
        child: build(null),
      ),
    );
    return DragItem(
      key: ValueKey('drag_${n.id}'),
      node: n,
      ids: dragIds?.call(n) ?? [n.id],
      onHold: hold,
      child: target,
    );
  }
}
