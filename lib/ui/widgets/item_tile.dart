import 'dart:async';

import '../../data/marks.dart';
import '../../data/lifestyle.dart';
import '../../data/recipe.dart';

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/card_utils.dart';
import '../../data/criteria.dart';
import '../../data/covers.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import 'video_view.dart' show VideoStills;
import '../../data/story.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../../data/vault.dart';
import '../theme.dart';
import 'item_icon.dart';
import '../ages/age_chip.dart';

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
                  Positioned(left: 0, top: 0, child: NoteAgeBadge(node)),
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

  Widget _icon() => CoverIcon(node: node, vault: vault);
}

class TileLabel extends StatelessWidget {
  final String text;
  const TileLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      // Two lines always: icons of a row stand level, however long the names.
      height: MediaQuery.textScalerOf(context).scale(12) * 1.15 * 2 + 3,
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
  String? _marks;
  List<Uint8List> _got = const [];

  /// What to show now; read when it is another than before.
  void _look(List<Cover> l) {
    final marks = l.map(coverMark).join(' ');
    if (marks == _marks) return;
    _marks = marks;
    final v = widget.vault;
    final ready = [for (final c in l) coverReady(v, c)];
    if (!ready.contains(null)) {
      _got = ready.cast();
      return;
    }
    // The old picture stays until the new one is here, unless it is gone.
    if (l.isEmpty) _got = const [];
    unawaited(() async {
      final got = await Future.wait([for (final c in l) _read(c)]);
      if (mounted && _marks == marks) {
        setState(() => _got = [...got.nonNulls]);
      }
    }());
  }

  Future<Uint8List?> _read(Cover c) async {
    final a = c.att;
    if (a?.kind == AttachmentKind.video) {
      return (await VideoStills.of(
        widget.vault,
        context.services,
        a!,
        wanted: () => mounted,
      ))?.jpg;
    }
    return coverPicture(widget.vault, c);
  }

  @override
  void didUpdateWidget(CoverIcon old) {
    super.didUpdateWidget(old);
    if (old.node.id != widget.node.id) _got = const [];
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.node, v = widget.vault;
    final cover = coverOf(v, n);
    _look(n.isFolder ? folderCovers(v, n) : [?cover]);
    return ItemIcon(
      node: n,
      size: widget.size,
      locked: n.isFolder && n.isLocked,
      photo: n.isFolder ? null : _got.firstOrNull,
      inside: n.isFolder ? _got : const [],
      photos: n.type == NodeType.note && n.template == null && cover != null
          ? picturesOf(v, n).$1.length
          : 0,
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
              NoteAgeBadge(node),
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
      return n.readText.trim().split('\n').first;
  }
}
