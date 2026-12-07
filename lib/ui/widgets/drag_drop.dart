import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'item_icon.dart';

/// Ids of the dragged items (one note, or everything selected).
typedef DragIds = List<String>;

/// Hold to pick an item up and drag it somewhere. Holding without moving
/// still opens the item's menu ([onHold]) once the finger is lifted.
class DragItem extends StatefulWidget {
  final Node node;
  final DragIds ids;
  final VoidCallback? onHold;
  final Widget child;
  const DragItem({
    super.key,
    required this.node,
    required this.ids,
    required this.child,
    this.onHold,
  });

  @override
  State<DragItem> createState() => _DragItemState();
}

class _DragItemState extends State<DragItem> {
  Offset? _down;
  double _moved = 0;

  void _end(bool accepted) {
    if (!accepted && _moved < 12) widget.onHold?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        _down = e.position;
        _moved = 0;
      },
      onPointerMove: (e) {
        if (_down != null) {
          _moved = math.max(_moved, (e.position - _down!).distance);
        }
      },
      child: LongPressDraggable<DragIds>(
        data: widget.ids,
        feedback: DragBadge(node: widget.node, count: widget.ids.length),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        childWhenDragging: Opacity(opacity: 0.35, child: widget.child),
        onDragEnd: (d) => _end(d.wasAccepted),
        child: widget.child,
      ),
    );
  }
}

/// What follows the finger while dragging.
class DragBadge extends StatelessWidget {
  final Node node;
  final int count;
  const DragBadge({super.key, required this.node, required this.count});

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(-30, -70),
      child: Material(
        color: Colors.transparent,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 64,
              height: 64,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: NColors.bar.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(blurRadius: 10, color: Colors.black38),
                ],
              ),
              child: FittedBox(child: ItemIcon(node: node)),
            ),
            if (count > 1)
              Positioned(
                right: -6,
                top: -6,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: context.accent,
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onPrimary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether [ids] may be dropped into folder [folderId] (null = home).
bool canDropInto(Vault v, DragIds ids, String? folderId) {
  if (ids.isEmpty || ids.contains(folderId)) return false;
  return ids.every((id) {
    final n = v.get(id);
    return n != null && n.parentId != folderId && v.canMove(id, folderId);
  });
}

/// Whether [ids] may be dropped onto the note [target] (merge or link).
bool canDropOnNote(Vault v, DragIds ids, Node target) =>
    !target.isFolder &&
    ids.isNotEmpty &&
    !ids.contains(target.id) &&
    ids.every((id) => !(v.get(id)?.isFolder ?? true));

/// Highlights [child] while something droppable hovers over it.
class DropHighlight extends StatelessWidget {
  final bool active;
  final Widget child;
  final double radius;
  const DropHighlight({
    super.key,
    required this.active,
    required this.child,
    this.radius = 6,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        color: active ? context.accent.withValues(alpha: 0.22) : null,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: active ? context.accent : Colors.transparent,
          width: 2,
        ),
      ),
      child: child,
    );
  }
}

/// A place items can be dropped to move them into [folderId].
class FolderDropTarget extends StatelessWidget {
  final String? folderId;
  final Widget child;
  final void Function(DragIds ids, String? folderId) onDrop;
  final double radius;
  const FolderDropTarget({
    super.key,
    required this.folderId,
    required this.child,
    required this.onDrop,
    this.radius = 6,
  });

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return DragTarget<DragIds>(
      onWillAcceptWithDetails: (d) => canDropInto(v, d.data, folderId),
      onAcceptWithDetails: (d) => onDrop(d.data, folderId),
      builder: (c, candidates, _) => DropHighlight(
        active: candidates.isNotEmpty,
        radius: radius,
        child: child,
      ),
    );
  }
}

/// "Главная › Аниме › Наруто" under the title of a folder. Every level
/// above is a tap (and a drop) away.
class FolderPathBar extends StatelessWidget {
  final String folderId;
  final void Function(String? id) onOpen;
  final void Function(DragIds ids, String? folderId) onDrop;
  const FolderPathBar({
    super.key,
    required this.folderId,
    required this.onOpen,
    required this.onDrop,
  });

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final path = v.path(folderId);
    Widget level(String? id, String label) => FolderDropTarget(
      folderId: id,
      onDrop: onDrop,
      child: InkWell(
        key: Key('path_${id ?? 'root'}'),
        borderRadius: BorderRadius.circular(6),
        onTap: () => onOpen(id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: id == null
              ? Icon(Icons.home, size: 18, color: NColors.textDim)
              : Text(label, style: TextStyle(color: NColors.textDim)),
        ),
      ),
    );
    final sep = Icon(Icons.chevron_right, size: 16, color: NColors.textDim);
    return Container(
      color: NColors.bar,
      height: 36,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: c.maxWidth - 12),
            child: Row(
              children: [
                level(null, 'Главная'),
                for (final n in path.take(path.length - 1)) ...[
                  sep,
                  level(n.id, n.displayTitle),
                ],
                sep,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    path.isEmpty ? '' : path.last.displayTitle,
                    style: TextStyle(
                      color: NColors.text,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
