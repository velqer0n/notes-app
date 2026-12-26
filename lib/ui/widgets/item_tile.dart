import '../../data/lifestyle.dart';
import '../../data/recipe.dart';

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/card_utils.dart';
import '../../data/criteria.dart';
import '../../data/models.dart';
import '../../data/story.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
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
    final spec = vault.sortFor(node.parentId);
    final score = spec.mode == SortMode.rating && !node.isFolder
        ? scoreOf(node, spec.score, vault.settings)
        : 0.0;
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
              child: Stack(
                children: [
                  Positioned.fill(child: FittedBox(child: _icon())),
                  if (score > 0)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        key: Key('tileScore_${node.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: NColors.background.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: NColors.yellow, width: 1),
                        ),
                        child: Text(
                          scoreText(score),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: NColors.yellow,
                          ),
                        ),
                      ),
                    ),
                ],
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
    if (!node.isFolder && photoId != null) {
      return CoverIcon(node: node, vault: vault);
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
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, height: 1.15, color: NColors.text),
      ),
    );
  }
}

/// Item icon that shows the note's cover photo when it has one.
class CoverIcon extends StatefulWidget {
  final Node node;
  final Vault vault;
  final double size;
  const CoverIcon({
    super.key,
    required this.node,
    required this.vault,
    this.size = 56,
  });
  @override
  State<CoverIcon> createState() => _CoverIconState();
}

class _CoverIconState extends State<CoverIcon> {
  String? get _photoId =>
      widget.node.isFolder ? null : widget.node.data['photoId'] as String?;
  late String? _loaded = _photoId;
  late Future<Uint8List?> _f = _load();

  Future<Uint8List?> _load() async {
    final id = _loaded;
    if (id == null) return null;
    try {
      return await widget.vault.readAttachment(id);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(CoverIcon old) {
    super.didUpdateWidget(old);
    if (_loaded != _photoId) {
      _loaded = _photoId;
      _f = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded == null) {
      return ItemIcon(
        node: widget.node,
        size: widget.size,
        locked: widget.node.isFolder && widget.node.isLocked,
      );
    }
    return FutureBuilder<Uint8List?>(
      future: _f,
      builder: (_, s) =>
          ItemIcon(node: widget.node, size: widget.size, photo: s.data),
    );
  }
}

/// One line of the list view: icon, title, details, rating.
class ItemRow extends StatelessWidget {
  final Node node;
  final Vault vault;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  const ItemRow({
    super.key,
    required this.node,
    required this.vault,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final sub = nodeSummary(vault, node);
    final byCriteria =
        vault.sortFor(node.parentId).score == ScoreKind.criteria &&
        criteriaScore(node, vault.settings) > 0;
    final score = scoreOf(
      node,
      vault.sortFor(node.parentId).score,
      vault.settings,
    );
    return Material(
      color: selected
          ? NColors.yellow.withValues(alpha: 0.15)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: NColors.panel)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 46,
                height: 42,
                child: FittedBox(
                  child: CoverIcon(node: node, vault: vault),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16),
                    ),
                    if (sub.isNotEmpty)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: NColors.textDim),
                      ),
                  ],
                ),
              ),
              if (score > 0) ...[
                Icon(
                  byCriteria ? Icons.insights : Icons.star,
                  size: 16,
                  color: NColors.yellow,
                ),
                Text(
                  scoreText(score),
                  key: Key('score_${node.id}'),
                  style: const TextStyle(color: NColors.yellow),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Short description under the title in the list view.
String nodeSummary(Vault v, Node n) {
  String join(Iterable<String> parts) =>
      parts.where((p) => p.trim().isNotEmpty).join(' · ');
  switch (n.type) {
    case NodeType.folder:
      final c = v.childCount(n.id);
      return n.isLocked && v.needsUnlock(n) ? 'под паролем' : '$c шт.';
    case NodeType.account:
      return join([n.str('login'), n.str('email')]);
    case NodeType.person:
      return join([n.str('relation'), n.str('phone')]);
    case NodeType.checklist:
      final items = n.items;
      return items.isEmpty
          ? ''
          : '${items.where((i) => i.done).length} из ${items.length}';
    case NodeType.note:
      switch (n.template?.id) {
        case 'title':
          final p = progressOf(n);
          final where = stoppedWhere(n);
          return join([
            n.str('kind'),
            n.str('status') + (where == null ? '' : ' $where'),
            if (where == null && partsOf(n).done > 0)
              '${partsOf(n).done}${partsOf(n).total > 0 ? '/${partsOf(n).total}' : ''} '
                  '${progressUnits(n.str('kind')).partsShort}',
            if (where == null && p.done > 0)
              '${p.total > 0 ? '${p.done}/${p.total}' : p.done} '
                  '${progressUnits(n.str('kind')).itemsShort}',
            ...((n.data['genres'] as List?) ?? []).whereType<String>().take(3),
          ]);
        case 'character':
          return join([
            v.get(n.data['sourceId'] as String?)?.displayTitle ?? '',
            n.str('role'),
          ]);
        case 'group':
          return join([n.str('kind'), '${v.membersOf(n).length} участн.']);
        case 'card':
          return join([n.str('bank'), maskCardNumber(n.str('number'))]);
        case 'story':
          final parts = storyParts(n);
          return join([
            n.str('author'),
            n.str('status'),
            if (parts.isNotEmpty) ...[
              if (parts.length > 1) partsLabel(parts.length),
              wordsLabel(parts.fold(0, (a, s) => a + s.words)),
            ],
          ]);
        case 'recipe':
          return join([
            n.str('category'),
            if (totalMinutes(n) > 0) formatMinutes(totalMinutes(n)),
            if (n.str('servings').isNotEmpty) '${n.str('servings')} порц.',
          ]);
        case 'top' || 'tier':
          return n.str('category');
        case 'wifi':
          return join([n.str('ssid'), n.str('security')]);
        case 'ecp':
          final until = parseDay(n.data['expiry']);
          return join([
            n.str('owner'),
            if (until != null) 'до ${showDay(until)}',
          ]);
        case 'doc':
          final exp = parseDay(n.data['expiry']);
          return join([
            n.str('kind'),
            n.str('owner'),
            if (exp != null) 'до ${showDay(exp)}',
          ]);
        case 'med':
          return join([
            n.str('whom'),
            n.str('dose'),
            timesOf(n, 'times').join(', '),
          ]);
        case 'workout':
          final ex = exercisesOf(n);
          return join([
            showDay(workoutDay(n)),
            n.str('kind'),
            if (ex.isNotEmpty) '${ex.length} упр.',
          ]);
        case 'place':
          return join([n.str('kind'), n.str('status'), n.str('address')]);
        case 'car':
          final left = oilLeft(n);
          return join([
            n.str('plate'),
            if (n.str('mileage').isNotEmpty) '${n.str('mileage')} км',
            if (left != null)
              left > 0
                  ? 'масло через ${groupDigits(left)} км'
                  : 'пора менять масло',
          ]);
        case 'technique':
          return join([
            n.str('meaning'),
            v.get(n.data['sourceId'] as String?)?.displayTitle ?? '',
            n.str('kind'),
            if (n.str('rank').isNotEmpty) 'ранг ${n.str('rank')}',
          ]);
        case 'location':
          return join([
            n.str('kind'),
            v.get(n.data['partOf'] as String?)?.displayTitle ??
                v.get(n.data['sourceId'] as String?)?.displayTitle ??
                '',
          ]);
      }
      return n.text.trim().split('\n').first;
  }
}
