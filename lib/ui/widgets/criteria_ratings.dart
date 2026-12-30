import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart';
import '../../data/models.dart';

export '../../data/criteria.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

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
  static String _one(double v) => v.toStringAsFixed(1).replaceAll('.', ',');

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
    node.criteriaOwn = node.criteriaOwn..add(c);
    if (!node.criteria.containsKey(c)) {
      _rate(c, 0);
    } else {
      widget.onChanged();
      setState(() {});
    }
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
    node.criteriaOwn = node.criteriaOwn..remove(c);
    node.criteriaOff = node.criteriaOff..add(c);
    widget.onChanged();
    setState(() {});
  }

  Future<void> _pickSet() async {
    final auto = criteriaSet(autoSetId(node));
    final own = node.data['critSet'] as String?;
    final cur = own != null && setIdOf(node) == own ? own : null;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Набор критериев')),
              ListTile(
                key: const Key('critSet_auto'),
                leading: Icon(
                  cur == null
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                title: Text('Сам по меткам и роли (${auto?.name ?? '—'})'),
                onTap: () => Navigator.pop(c, ''),
              ),
              for (final set in setsFor(node))
                ListTile(
                  key: Key('critSet_${set.id}'),
                  leading: Icon(
                    cur == set.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text(set.name),
                  subtitle: Text(
                    setItems(set.id, context.vault.settings).join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(c, set.id),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    chooseSet(node, r.isEmpty ? null : r);
    widget.onChanged();
    setState(() {});
  }

  void _toggleType(String a) {
    final cur = archetypesOf(node);
    final next = cur.contains(a) ? (cur..remove(a)) : [...cur, a];
    if (next.isEmpty) {
      node.data.remove('archetype');
    } else {
      node.data['archetype'] = next;
    }
    widget.onChanged();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.vault.settings;
    final values = node.criteria;
    final rated = values.entries.where((e) => e.value > 0).toList();
    final list = widget.readOnly
        ? [for (final e in rated) e.key]
        : criteriaFor(node, context.vault.inSight, settings);
    final setId = setIdOf(node);
    final set = criteriaSet(setId);
    final waifu = setId == 'waifu';
    final types = archetypesOf(node);
    if (list.isEmpty && widget.readOnly && types.isEmpty) {
      return const SizedBox.shrink();
    }
    final avg = criteriaAvg(node, settings);
    final avgAll = criteriaAvg(node, settings, withTypes: true);
    final count = criteriaCount(node, settings);
    final partial = count.rated < count.total
        ? ' · ${count.rated} из ${count.total}'
        : '';
    final typeItems = archetypeItems(node, settings).toSet();
    final hasTypeScore =
        avgAll != avg && rated.any((e) => typeItems.contains(e.key));
    final dim = TextStyle(color: NColors.textDim);
    // A panel like «Оценить» above, so it reads as part of the score.
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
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
                  Text('По критериям', style: dim),
                  Expanded(
                    child: Text(
                      set == null ? '' : ' · ${set.name}',
                      key: set == null ? null : const Key('critSetName'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim, fontSize: 12),
                    ),
                  ),
                  if (avg > 0)
                    Flexible(
                      flex: 2,
                      child: Text(
                        hasTypeScore
                            ? '${_one(avg)} · в типаже ${_one(avgAll)}$partial'
                            : 'среднее ${_one(avg)}$partial',
                        key: const Key('criteriaAvg'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: dim,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_open) ...[
            if (count.rated > 0 && count.rated * 2 < count.total)
              Padding(
                key: const Key('criteriaPartial'),
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'Оценено ${count.rated} из ${count.total}: в сортировку и '
                  'тир-листы среднее попадёт, когда будет оценена хотя бы '
                  'половина',
                  style: dim.copyWith(fontSize: 12),
                ),
              ),
            if (!widget.readOnly && setsFor(node).length > 1)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('critSetPick'),
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text('Набор: ${set?.name ?? '—'}'),
                  onPressed: _pickSet,
                ),
              ),
            if (waifu && (!widget.readOnly || types.isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Типаж:', style: dim),
                    for (final a in widget.readOnly ? types : archetypes.keys)
                      FilterChip(
                        key: Key('arch_$a'),
                        visualDensity: VisualDensity.compact,
                        label: Text(a),
                        selected: types.contains(a),
                        onSelected: widget.readOnly
                            ? null
                            : (_) => _toggleType(a),
                      ),
                  ],
                ),
              ),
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
              Wrap(
                spacing: 6,
                children: [
                  for (final c in set?.optional ?? const <String>[])
                    if (!list.contains(c))
                      ActionChip(
                        key: Key('critOpt_$c'),
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text(c),
                        onPressed: () {
                          node.criteriaOff = node.criteriaOff..remove(c);
                          _rate(c, 0);
                        },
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
      ),
    );
  }
}
