import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// Ready-made criteria per template (titles also per kind).
List<String> defaultCriteria(Node n) {
  final t = n.template?.id;
  if (t == 'title') {
    return switch (n.str('kind')) {
      'Игра' => ['Геймплей', 'Сюжет', 'Графика', 'Музыка'],
      'Книга' || 'Ранобэ' => ['Сюжет', 'Персонажи', 'Мир', 'Концовка'],
      'Манга' || 'Манхва' => ['Сюжет', 'Персонажи', 'Рисовка', 'Концовка'],
      'Фильм' ||
      'Сериал' => ['Сюжет', 'Персонажи', 'Актёры', 'Музыка', 'Концовка'],
      _ => ['Сюжет', 'Персонажи', 'Рисовка', 'Музыка', 'Концовка'],
    };
  }
  return switch (t) {
    'character' => ['Внешность', 'Характер', 'История', 'Сила'],
    'group' => ['Участники', 'История'],
    'recipe' => ['Вкус', 'Простота'],
    'place' => ['Еда', 'Атмосфера', 'Сервис', 'Цены'],
    'technique' => ['Сила', 'Зрелищность'],
    'location' => ['Атмосфера', 'История'],
    _ => const [],
  };
}

extension NodeCriteria on Node {
  /// Ratings by criterion ("Внешность" → 9). 0 = added but not rated yet.
  Map<String, int> get criteria => {
    for (final e in ((data['ratings'] as Map?) ?? {}).entries)
      if (e.key is String && e.value is int) e.key as String: e.value as int,
  };
  set criteria(Map<String, int> v) {
    if (v.isEmpty) {
      data.remove('ratings');
    } else {
      data['ratings'] = v;
    }
  }

  /// Ready-made criteria the user removed from this note.
  Set<String> get criteriaOff =>
      ((data['ratingsOff'] as List?) ?? []).whereType<String>().toSet();
  set criteriaOff(Set<String> v) {
    if (v.isEmpty) {
      data.remove('ratingsOff');
    } else {
      data['ratingsOff'] = v.toList()..sort();
    }
  }
}

/// Criteria offered on [n]: ready-made ones, those used in other notes of
/// the same template (own criteria are remembered that way) and its own.
List<String> criteriaFor(Node n, Iterable<Node> all) {
  final own = n.criteria.keys;
  final defaults = defaultCriteria(n);
  final used = <String>{};
  final t = n.template?.id;
  for (final o in all) {
    if (o.id == n.id || o.isTrashed || o.template?.id != t) continue;
    used.addAll(o.criteria.keys);
  }
  final off = n.criteriaOff;
  final extra = {...used, ...own}.difference(defaults.toSet()).toList()..sort();
  return [
    for (final c in defaults)
      if (!off.contains(c) || own.contains(c)) c,
    for (final c in extra)
      if (!off.contains(c) || own.contains(c)) c,
  ];
}

/// "Внешность ★★★★★★★★★☆ 9" rows under the overall rating.
class CriteriaRatings extends StatefulWidget {
  final Node node;
  final bool readOnly;
  final VoidCallback onChanged;
  const CriteriaRatings({
    super.key,
    required this.node,
    required this.readOnly,
    required this.onChanged,
  });

  @override
  State<CriteriaRatings> createState() => _CriteriaRatingsState();
}

class _CriteriaRatingsState extends State<CriteriaRatings> {
  late bool _open = widget.node.criteria.values.any((v) => v > 0);

  Node get node => widget.node;

  void _rate(String c, int v) {
    node.criteria = {...node.criteria, c: v};
    widget.onChanged();
    setState(() {});
  }

  Future<void> _addOwn() async {
    final name = await promptText(
      context,
      'Что оценить?',
      hint: 'например: озвучка, боевые сцены',
    );
    final c = name?.trim() ?? '';
    if (c.isEmpty || !mounted) return;
    node.criteriaOff = node.criteriaOff..remove(c);
    if (!node.criteria.containsKey(c)) _rate(c, 0);
  }

  Future<void> _remove(String c) async {
    final ok = await confirm(
      context,
      'Убрать «$c» из этой заметки?',
      message: 'В других заметках оценка остаётся.',
      ok: 'УБРАТЬ',
    );
    if (!ok || !mounted) return;
    node.criteria = node.criteria..remove(c);
    node.criteriaOff = node.criteriaOff..add(c);
    widget.onChanged();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final values = node.criteria;
    final rated = values.entries.where((e) => e.value > 0).toList();
    final list = widget.readOnly
        ? [for (final e in rated) e.key]
        : criteriaFor(node, context.vault.all);
    if (list.isEmpty && widget.readOnly) return const SizedBox.shrink();
    final avg = rated.isEmpty
        ? null
        : rated.map((e) => e.value).reduce((a, b) => a + b) / rated.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('criteriaToggle'),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: NColors.textDim,
                ),
                const SizedBox(width: 4),
                Text('По критериям', style: TextStyle(color: NColors.textDim)),
                const Spacer(),
                if (avg != null)
                  Text(
                    'среднее ${avg.toStringAsFixed(1).replaceAll('.', ',')}',
                    key: const Key('criteriaAvg'),
                    style: TextStyle(color: NColors.textDim),
                  ),
              ],
            ),
          ),
        ),
        if (_open) ...[
          for (final c in list)
            Row(
              children: [
                SizedBox(
                  width: 96,
                  child: GestureDetector(
                    onLongPress: widget.readOnly ? null : () => _remove(c),
                    child: Text(
                      c,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                for (var i = 1; i <= 10; i++)
                  Expanded(
                    child: GestureDetector(
                      key: Key('crit_${c}_$i'),
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.readOnly
                          ? null
                          : () => _rate(c, values[c] == i ? 0 : i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Icon(
                          i <= (values[c] ?? 0)
                              ? Icons.star
                              : Icons.star_border,
                          color: NColors.yellow,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 26,
                  child: Text(
                    (values[c] ?? 0) == 0 ? '—' : '${values[c]}',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
              ],
            ),
          if (!widget.readOnly)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('criteriaAdd'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Свой критерий'),
                onPressed: _addOwn,
              ),
            ),
          if (!widget.readOnly && list.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'Удержите название, чтобы убрать критерий из этой заметки.',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
        ],
      ],
    );
  }
}
