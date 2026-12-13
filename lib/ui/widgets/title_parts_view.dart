import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'episode_grid.dart' show episodeColor;

IconData partIcon(String kind) => switch (kind) {
  'Фильм' => Icons.movie,
  'OVA / спешл' => Icons.star_border,
  'Эпилог' => Icons.last_page,
  'Том' => Icons.menu_book,
  'Другое' => Icons.more_horiz,
  _ => Icons.tv,
};

String _one(double v) =>
    v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',');

/// Seasons, films, epilogues of one title: each with its episodes, year,
/// own rating and how far it is watched. The title's progress and episode
/// grid follow them.
class TitlePartsView extends StatelessWidget {
  final Node title;
  final bool viewMode;
  const TitlePartsView({
    super.key,
    required this.title,
    required this.viewMode,
  });

  @override
  Widget build(BuildContext context) {
    final ranges = title.partRanges;
    if (viewMode && ranges.isEmpty) return const SizedBox.shrink();
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final avg = partsAverage(title);
    return Container(
      key: const Key('titleParts'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ranges.isEmpty
                      ? 'Сезоны, фильмы, эпилоги'
                      : 'Части (${ranges.length})',
                  style: dim,
                ),
              ),
              if (avg > 0)
                Text(
                  'в среднем ${_one(avg)}',
                  key: const Key('partsAvg'),
                  style: TextStyle(color: episodeColor(avg.round())),
                ),
              if (avg > 0 && !viewMode && title.rating != avg.round())
                IconButton(
                  key: const Key('partsAvgToRating'),
                  tooltip: 'Сделать общей оценкой (${avg.round()})',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.south_west, size: 18),
                  onPressed: () async {
                    title.data['rating'] = avg.round();
                    await context.vault.save(title);
                  },
                ),
            ],
          ),
          for (final r in ranges) _row(context, r),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addPart'),
                icon: const Icon(Icons.playlist_add),
                label: Text(
                  ranges.isEmpty
                      ? 'Разделить на части (сезоны, фильм…)'
                      : 'Часть',
                ),
                onPressed: () => _edit(context, -1),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, PartRange r) {
    final p = partProgress(title, r);
    final score = partScore(title, r);
    final eps = partEpisodeAvg(title, r);
    final i = title.titleParts.indexWhere((x) => x.id == r.part.id);
    final unit = progressUnits(title.str('kind')).itemsShort;
    final sub = [
      if (r.part.year.isNotEmpty) r.part.year,
      if (p.total > 0) '${p.total} $unit',
      if (r.part.rating > 0 && eps > 0) 'серии ${_one(eps)}',
      if (r.part.note.isNotEmpty) r.part.note,
    ].join(' · ');
    final done = p.total > 0 && p.done >= p.total;
    return InkWell(
      key: Key('part_$i'),
      onTap: viewMode ? null : () => _edit(context, i),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(
              partIcon(r.part.kind),
              size: 22,
              color: done ? NColors.ok : context.accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(partLabel(title, r.part)),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim, fontSize: 12),
                    ),
                  if (p.total > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: LinearProgressIndicator(
                        value: p.done / p.total,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        color: done ? NColors.ok : context.accent,
                        backgroundColor: NColors.background,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 56,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (score > 0)
                    Text(
                      _one(score),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: episodeColor(score.round()),
                      ),
                    ),
                  Text(
                    done
                        ? 'готово'
                        : p.done > 0
                        ? '${p.done}/${p.total}'
                        : '',
                    style: TextStyle(color: NColors.textDim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, int index) async {
    final vault = context.vault;
    final list = title.titleParts;
    final r = await showDialog<TitlePart>(
      context: context,
      builder: (_) => PartDialog(
        initial: index >= 0
            ? list[index]
            : TitlePart(
                kind: list.isEmpty ? 'Сезон' : list.last.kind,
                count: list.isEmpty ? progressOf(title).total : 0,
                year: list.isEmpty ? title.str('year') : '',
              ),
        canDelete: index >= 0,
        canMoveUp: index > 0,
        unit: progressUnits(title.str('kind')).items,
      ),
    );
    if (r == null) return;
    if (r.kind == '\u0000up') {
      list.insert(index - 1, list.removeAt(index));
    } else if (r.kind.isEmpty) {
      list.removeAt(index);
    } else if (index >= 0) {
      list[index] = r;
    } else {
      list.add(r);
    }
    applyParts(title, list);
    await vault.save(title);
  }
}

class PartDialog extends StatefulWidget {
  final TitlePart initial;
  final bool canDelete;
  final bool canMoveUp;
  final String unit;
  const PartDialog({
    super.key,
    required this.initial,
    required this.canDelete,
    required this.canMoveUp,
    required this.unit,
  });

  @override
  State<PartDialog> createState() => _PartDialogState();
}

class _PartDialogState extends State<PartDialog> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _count = TextEditingController(
    text: widget.initial.count > 0 ? '${widget.initial.count}' : '',
  );
  late final _year = TextEditingController(text: widget.initial.year);
  late final _note = TextEditingController(text: widget.initial.note);
  late String _kind = widget.initial.kind;
  late int _rating = widget.initial.rating;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    _year.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.canDelete ? 'Часть' : 'Новая часть'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final k in partKinds)
                ChoiceChip(
                  key: Key('partKind_$k'),
                  avatar: Icon(partIcon(k), size: 16),
                  label: Text(k),
                  selected: _kind == k,
                  onSelected: (_) => setState(() {
                    _kind = k;
                    if (k == 'Фильм' && _count.text.isEmpty) _count.text = '1';
                  }),
                ),
            ],
          ),
          TextField(
            key: const Key('partName'),
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Название (можно пусто)',
              hintText: 'Ultra Romantic, «Первый поцелуй…»',
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('partCount'),
                  controller: _count,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: widget.unit),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('partYear'),
                  controller: _year,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Год'),
                ),
              ),
            ],
          ),
          TextField(
            key: const Key('partNote'),
            controller: _note,
            decoration: const InputDecoration(labelText: 'Заметка'),
          ),
          const SizedBox(height: 12),
          Text(
            _rating == 0 ? 'Оценка: нет' : 'Оценка: $_rating из 10',
            style: TextStyle(color: NColors.textDim),
          ),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (var r = 1; r <= 10; r++)
                ChoiceChip(
                  key: Key('partRate_$r'),
                  label: Text('$r'),
                  selected: _rating == r,
                  selectedColor: episodeColor(r).withValues(alpha: 0.6),
                  onSelected: (_) =>
                      setState(() => _rating = _rating == r ? 0 : r),
                ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      if (widget.canMoveUp)
        IconButton(
          key: const Key('partUp'),
          tooltip: 'Выше',
          icon: const Icon(Icons.arrow_upward),
          onPressed: () => Navigator.pop(context, TitlePart(kind: '\u0000up')),
        ),
      if (widget.canDelete)
        TextButton(
          key: const Key('partDelete'),
          onPressed: () => Navigator.pop(context, TitlePart(kind: '')),
          child: const Text('УДАЛИТЬ', style: TextStyle(color: NColors.danger)),
        ),
      TextButton(
        key: const Key('partSave'),
        onPressed: () => Navigator.pop(
          context,
          TitlePart(
            id: widget.initial.id,
            name: _name.text.trim(),
            kind: _kind,
            count: int.tryParse(_count.text.trim()) ?? 0,
            year: _year.text.trim(),
            rating: _rating,
            note: _note.text.trim(),
            src: widget.initial.src,
          ),
        ),
        child: const Text('СОХРАНИТЬ'),
      ),
    ],
  );
}
