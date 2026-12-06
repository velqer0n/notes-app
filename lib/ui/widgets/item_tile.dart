import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart';
import '../theme.dart';
import 'item_icon.dart';

/// E-notty style tile: big icon with the name in an outlined box below.
class ItemTile extends StatelessWidget {
  final Node node;
  final Vault vault;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  const ItemTile({
    super.key,
    required this.node,
    required this.vault,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        decoration: selected
            ? BoxDecoration(
                color: NColors.yellow.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: NColors.yellow),
              )
            : null,
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
        child: Column(
          children: [
            Expanded(
              child: FittedBox(
                child: _icon(),
              ),
            ),
            const SizedBox(height: 3),
            TileLabel(node.displayTitle),
          ],
        ),
      ),
    );
  }

  Widget _icon() {
    final locked = node.isFolder && node.isLocked;
    final photoId = node.data['photoId'] as String?;
    if (node.type == NodeType.person && photoId != null) {
      return _PersonIcon(node: node, vault: vault, photoId: photoId);
    }
    return ItemIcon(node: node, locked: locked);
  }
}

class TileLabel extends StatelessWidget {
  final String text;
  const TileLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: NColors.border, width: 1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, height: 1.15, color: NColors.text),
      ),
    );
  }
}

class _PersonIcon extends StatefulWidget {
  final Node node;
  final Vault vault;
  final String photoId;
  const _PersonIcon({required this.node, required this.vault, required this.photoId});
  @override
  State<_PersonIcon> createState() => _PersonIconState();
}

class _PersonIconState extends State<_PersonIcon> {
  late Future<Uint8List?> _f = _load();

  Future<Uint8List?> _load() async {
    try {
      return await widget.vault.readAttachment(widget.photoId);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(_PersonIcon old) {
    super.didUpdateWidget(old);
    if (old.photoId != widget.photoId) _f = _load();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _f,
      builder: (_, s) => ItemIcon(node: widget.node, photo: s.data),
    );
  }
}
