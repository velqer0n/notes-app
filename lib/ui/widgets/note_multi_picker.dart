import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/suggest.dart';
import '../../data/vault.dart';
import '../theme.dart';
import '../app_scope.dart';
import 'item_tile.dart' show CoverIcon;

/// Secret or personal notes never offered for a top.
const _private = {'card', 'doc', 'ecp', 'wifi', 'med', 'car'};

/// What the picker shows: everything, or one kind of note.
enum PickKind { all, titles, characters, other }

const _kindLabels = {
  PickKind.all: 'Все',
  PickKind.titles: 'Тайтлы',
  PickKind.characters: 'Персонажи',
  PickKind.other: 'Прочее',
};

bool _isKind(Node n, PickKind k) => switch (k) {
  PickKind.all => true,
  PickKind.titles => n.template?.id == 'title',
  PickKind.characters => n.template?.id == 'character',
  PickKind.other => !const {'title', 'character'}.contains(n.template?.id),
};

/// The filter that fits a top's "Что ранжируем".
PickKind pickKindFor(String? category) => switch (category) {
  'Персонажи' => PickKind.characters,
  'Аниме' ||
  'Игры' ||
  'Фильмы' ||
  'Сериалы' ||
  'Книги' ||
  'Манга' => PickKind.titles,
  _ => PickKind.all,
};

/// Picks several notes at once (anime, characters, anything) for a top or
/// a tier list. Notes in [already] are shown as added and can't be picked.
Future<List<Node>?> pickNotes(
  BuildContext context,
  Vault vault, {
  required String exclude,
  Set<String> already = const {},
  PickKind kind = PickKind.all,
  String? category,
  Node? near,
}) => showDialog<List<Node>>(
  context: context,
  builder: (_) => _MultiPicker(
    vault: vault,
    exclude: exclude,
    already: already,
    near: near,
    kind: kind,
    sub: subKindFor(category),
  ),
);

/// Title kind preselected for a top's "Что ранжируем".
String? subKindFor(String? category) => switch (category) {
  'Аниме' => 'Аниме',
  'Игры' => 'Игра',
  'Фильмы' => 'Фильм',
  'Сериалы' => 'Сериал',
  'Книги' => 'Книга',
  'Манга' => 'Манга',
  _ => null,
};

/// Second filter row: a title's kind (Аниме, Манга…), or where a
/// character is from (the group of its title, or the title itself).
String _subOf(Vault v, Node n) {
  if (n.template?.id == 'title') return n.str('kind');
  if (n.template?.id == 'character') {
    final src = v.get(n.data['sourceId'] as String?);
    if (src == null || v.isHidden(src) || v.isClosed(src)) return '';
    final g = src.str('franchise').trim();
    return g.isNotEmpty ? g : src.displayTitle;
  }
  return '';
}

class _MultiPicker extends StatefulWidget {
  final Vault vault;
  final String exclude;
  final Set<String> already;
  final PickKind kind;
  final String? sub;

  /// Notes close to this one (same surname, title, folder) come first.
  final Node? near;
  const _MultiPicker({
    required this.vault,
    required this.exclude,
    required this.already,
    this.near,
    required this.kind,
    this.sub,
  });

  @override
  State<_MultiPicker> createState() => _MultiPickerState();
}

class _MultiPickerState extends State<_MultiPicker> {
  String _q = '';
  late PickKind _kind = widget.kind;

  /// Selected chip of the second row; null = all.
  late String? _sub = widget.kind == PickKind.titles ? widget.sub : null;

  /// Picked in the order of tapping: that is the order they are added in.
  final List<Node> _picked = [];

  List<Node> _base() {
    final v = widget.vault;
    final base = _q.trim().isEmpty ? v.allNotes() : v.search(_q);
    final list = base
        .where(
          (n) =>
              !n.isFolder &&
              n.type != NodeType.account &&
              !_private.contains(n.template?.id) &&
              n.id != widget.exclude &&
              !const {'top', 'tier'}.contains(n.template?.id) &&
              _isKind(n, _kind),
        )
        .toList();
    final near = widget.near;
    if (near == null) return list;
    final score = {for (final n in list) n.id: suggestScore(v, near, n)};
    final order = {for (var i = 0; i < list.length; i++) list[i].id: i};
    return list..sort((a, b) {
      final c = score[b.id]!.compareTo(score[a.id]!);
      return c != 0 ? c : order[a.id]!.compareTo(order[b.id]!);
    });
  }

  String _subtitle(Node n) {
    final t = n.template;
    final kind = t?.id == 'title' && n.str('kind').isNotEmpty
        ? n.str('kind')
        : (t?.name ?? 'Заметка');
    return n.rating > 0 ? '$kind · ★ ${n.shownRating}' : kind;
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.vault;
    final base = _base();
    final hasSub = _kind == PickKind.titles || _kind == PickKind.characters;
    final counts = <String, int>{};
    if (hasSub) {
      for (final n in base) {
        final k = _subOf(v, n);
        if (k.isNotEmpty) counts[k] = (counts[k] ?? 0) + 1;
      }
    }
    final subs = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    if (_sub != null && !counts.containsKey(_sub)) _sub = null;
    final list = _sub == null
        ? base
        : base.where((n) => _subOf(v, n) == _sub).toList();
    final selectable = [
      for (final n in list)
        if (!widget.already.contains(n.id)) n,
    ];
    final allOn =
        selectable.isNotEmpty &&
        selectable.every((n) => _picked.any((p) => p.id == n.id));
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('pickManySearch'),
            decoration: const InputDecoration(
              hintText: 'Найти аниме, персонажа, заметку…',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 6),
          // Kind and title as two compact drop-downs on one line.
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              PopupMenuButton<PickKind>(
                key: const Key('pickKindMenu'),
                tooltip: 'Что показать',
                onSelected: (k) => setState(() {
                  _kind = k;
                  _sub = null;
                }),
                itemBuilder: (c) => [
                  for (final k in PickKind.values)
                    CheckedPopupMenuItem(
                      key: Key('pickKind_${k.name}'),
                      value: k,
                      checked: _kind == k,
                      child: Text(_kindLabels[k]!),
                    ),
                ],
                child: _DropChip(_kindLabels[_kind]!),
              ),
              if (subs.length > 1)
                PopupMenuButton<String>(
                  key: const Key('pickSubMenu'),
                  tooltip: _kind == PickKind.titles ? 'Тип тайтла' : 'Тайтл',
                  onSelected: (k) =>
                      setState(() => _sub = k.isEmpty ? null : k),
                  itemBuilder: (c) => [
                    for (final k in [null, ...subs])
                      CheckedPopupMenuItem(
                        key: Key('pickSub_${k ?? 'all'}'),
                        value: k ?? '',
                        checked: _sub == k,
                        child: Text(k == null ? 'Все' : '$k  ${counts[k]}'),
                      ),
                  ],
                  child: _DropChip(
                    _sub ??
                        (_kind == PickKind.titles ? 'Любой тип' : 'Все тайтлы'),
                    active: _sub != null,
                  ),
                ),
            ],
          ),
        ],
      ),
      contentPadding: const EdgeInsets.only(top: 8),
      content: SizedBox(
        width: 360,
        height: 400,
        child: Column(
          children: [
            if (selectable.isNotEmpty)
              ListTile(
                key: const Key('pickAll'),
                dense: true,
                leading: Icon(
                  allOn ? Icons.check_box : Icons.check_box_outline_blank,
                  color: allOn ? NColors.yellow : NColors.textDim,
                ),
                title: Text(
                  allOn
                      ? 'Снять выбор'
                      : 'Выбрать все показанные (${selectable.length})',
                ),
                onTap: () => setState(() {
                  if (allOn) {
                    _picked.removeWhere(
                      (p) => selectable.any((n) => n.id == p.id),
                    );
                  } else {
                    for (final n in selectable) {
                      if (!_picked.any((p) => p.id == n.id)) _picked.add(n);
                    }
                  }
                }),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final n = list[i];
                        final added = widget.already.contains(n.id);
                        final on = _picked.any((p) => p.id == n.id);
                        final pos = _picked.indexWhere((p) => p.id == n.id) + 1;
                        return ListTile(
                          key: Key('pickItem_${n.id}'),
                          enabled: !added,
                          leading: SizedBox(
                            width: 36,
                            child: CoverIcon(
                              node: n,
                              vault: context.vault,
                              size: 30,
                            ),
                          ),
                          title: Text(
                            n.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            added ? 'Уже в списке' : _subtitle(n),
                            maxLines: 1,
                          ),
                          trailing: added
                              ? Icon(Icons.check, color: NColors.textDim)
                              : on
                              ? CircleAvatar(
                                  radius: 13,
                                  backgroundColor: NColors.yellow,
                                  child: Text(
                                    '$pos',
                                    style: const TextStyle(
                                      color: Colors.black,
                                      fontSize: 12,
                                    ),
                                  ),
                                )
                              : Icon(
                                  Icons.radio_button_unchecked,
                                  color: NColors.textDim,
                                ),
                          onTap: () => setState(() {
                            if (on) {
                              _picked.removeWhere((p) => p.id == n.id);
                            } else {
                              _picked.add(n);
                            }
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('pickManyOk'),
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.pop(context, List<Node>.of(_picked)),
          child: Text(
            _picked.isEmpty ? 'ДОБАВИТЬ' : 'ДОБАВИТЬ (${_picked.length})',
          ),
        ),
      ],
    );
  }
}

/// A chip-looking button that opens a menu.
class _DropChip extends StatelessWidget {
  final String label;
  final bool active;
  const _DropChip(this.label, {this.active = true});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
    decoration: BoxDecoration(
      color: active ? NColors.yellow.withValues(alpha: 0.18) : null,
      border: Border.all(color: NColors.textDim.withValues(alpha: 0.5)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14),
          ),
        ),
        const Icon(Icons.arrow_drop_down, size: 20),
      ],
    ),
  );
}
