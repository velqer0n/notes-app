import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../theme.dart';

/// Colour of an episode rating: red → orange → green → gold.
Color episodeColor(int r) => switch (r) {
  >= 9 => const Color(0xFFFFD54F),
  >= 7 => const Color(0xFF81C784),
  >= 5 => const Color(0xFFFFB74D),
  >= 1 => const Color(0xFFE57373),
  _ => NColors.textDim,
};

const _block = 50;

/// Every episode / chapter as a cell: watched, own rating, filler, note.
/// Long series are split into blocks of 50; the current one is open.
/// Below — the diary: what was watched on which day.
class EpisodeGrid extends StatefulWidget {
  final Node title;
  final bool viewMode;
  const EpisodeGrid({super.key, required this.title, required this.viewMode});

  @override
  State<EpisodeGrid> createState() => _EpisodeGridState();
}

class _EpisodeGridState extends State<EpisodeGrid> {
  final _open = <int>{};
  bool _opened = false;
  bool _allDiary = false;

  Node get t => widget.title;

  @override
  Widget build(BuildContext context) {
    final p = progressOf(t);
    final marks = t.episodeMarks;
    final maxMarked = marks.keys.fold(0, (a, b) => b > a ? b : a);
    final count = p.total > 0
        ? p.total
        : [p.done, maxMarked].reduce((a, b) => a > b ? a : b) + 12;
    final diary = t.diary;
    if (widget.viewMode && p.done == 0 && marks.isEmpty && diary.isEmpty) {
      return const SizedBox.shrink();
    }
    final blocks = (count + _block - 1) ~/ _block;
    if (!_opened) {
      _opened = true;
      _open.add((p.done.clamp(0, count - 1)) ~/ _block);
    }
    final s = episodeStats(t);
    final unit = progressUnits(t.str('kind')).items;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return Container(
      key: const Key('episodeGrid'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('$unit по порядку', style: dim)),
              if (!widget.viewMode)
                IconButton(
                  key: const Key('markFillers'),
                  tooltip: 'Отметить филлеры',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.layers_clear, size: 20),
                  onPressed: () => _fillers(context, count),
                ),
            ],
          ),
          if (s.rated > 0 || s.fillers > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  if (s.rated > 0)
                    Text(
                      'средняя ${s.avg.toStringAsFixed(1)} · оценено ${s.rated}',
                      key: const Key('episodeAvg'),
                    ),
                  if (s.best != null)
                    Text(
                      'лучшая — ${s.best} (${marks[s.best]!.rating})',
                      style: TextStyle(color: episodeColor(10)),
                    ),
                  if (s.worst != null && s.worst != s.best)
                    Text(
                      'худшая — ${s.worst} (${marks[s.worst]!.rating})',
                      style: TextStyle(color: episodeColor(1)),
                    ),
                  if (s.fillers > 0) Text('филлеров ${s.fillers}', style: dim),
                ],
              ),
            ),
          for (var b = 0; b < blocks; b++) ...[
            if (blocks > 1) _blockHeader(b, count, p.done, marks),
            if (blocks == 1 || _open.contains(b))
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (
                    var i = b * _block + 1;
                    i <= count && i <= (b + 1) * _block;
                    i++
                  )
                    _cell(context, i, p.done, marks[i]),
                ],
              ),
          ],
          if (diary.isNotEmpty) ..._diary(diary, unit),
        ],
      ),
    );
  }

  Widget _blockHeader(int b, int count, int done, Map<int, EpisodeMark> m) {
    final from = b * _block + 1;
    final to = ((b + 1) * _block).clamp(0, count);
    final watched = (done - from + 1).clamp(0, to - from + 1);
    final open = _open.contains(b);
    return InkWell(
      key: Key('epBlock_$b'),
      onTap: () => setState(() => open ? _open.remove(b) : _open.add(b)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
            const SizedBox(width: 4),
            SizedBox(width: 70, child: Text('$from–$to')),
            Expanded(
              child: LinearProgressIndicator(
                value: watched / (to - from + 1),
                minHeight: 5,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$watched/${to - from + 1}',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, int i, int done, EpisodeMark? m) {
    final watched = i <= done;
    final next = i == done + 1;
    final r = m?.rating ?? 0;
    final filler = m?.filler ?? false;
    final accent = context.accent;
    final bg = r > 0
        ? episodeColor(r).withValues(alpha: watched ? 0.85 : 0.35)
        : watched
        ? accent.withValues(alpha: filler ? 0.12 : 0.28)
        : Colors.transparent;
    return InkWell(
      key: Key('ep_$i'),
      onTap: () => _edit(context, i),
      child: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: next
                ? accent
                : watched
                ? Colors.transparent
                : NColors.textDim.withValues(alpha: 0.35),
            width: next ? 2 : 1,
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Text(
              '$i',
              style: TextStyle(
                fontSize: i >= 1000 ? 10 : 12.5,
                fontWeight: r > 0 ? FontWeight.w700 : null,
                color: r > 0 && watched
                    ? Colors.black87
                    : filler
                    ? NColors.textDim
                    : null,
                decoration: filler ? TextDecoration.lineThrough : null,
              ),
            ),
            if (m != null && m.note.isNotEmpty)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, int i) async {
    final vault = context.vault;
    final unit = progressUnits(t.str('kind'));
    final r = await showModalBottomSheet<(EpisodeMark, bool)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EpisodeSheet(
        title:
            '${switch (unit.items) {
              'Главы' => 'Глава',
              'Эпизоды' => 'Эпизод',
              _ => 'Серия',
            }} $i',
        mark: t.episode(i),
        watched: i <= progressOf(t).done,
        readOnly: widget.viewMode,
      ),
    );
    if (r == null) return;
    final (mark, watchTo) = r;
    t.setEpisode(i, mark);
    if (watchTo) advanceProgress(t, i);
    await vault.save(t);
    if (mounted) setState(() {});
  }

  Future<void> _fillers(BuildContext context, int count) async {
    final vault = context.vault;
    final r = await showDialog<(int, int, bool)>(
      context: context,
      builder: (_) => _FillerDialog(count: count),
    );
    if (r == null) return;
    markFillers(t, r.$1, r.$2, r.$3);
    await vault.save(t);
    if (mounted) setState(() {});
  }

  List<Widget> _diary(List<DiaryEntry> diary, String unit) {
    final thisYear = DateFormat('d MMM', 'ru');
    final older = DateFormat('d MMM yyyy', 'ru');
    String fmtDay(DateTime d) =>
        (d.year == DateTime.now().year ? thisYear : older).format(d);
    final rows = diary.reversed.toList();
    final shown = _allDiary ? rows : rows.take(5).toList();
    final days = {for (final e in diary) e.day}.length;
    final lower = unit.toLowerCase();
    return [
      const Divider(height: 16),
      Row(
        children: [
          Expanded(
            child: Text(
              'Дневник · дней: $days',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ),
        ],
      ),
      for (final e in shown)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: 110,
                child: Text(
                  fmtDay(DateTime.tryParse(e.day) ?? DateTime(2000)),
                  style: TextStyle(color: context.accent, fontSize: 13),
                ),
              ),
              Expanded(
                child: Text(
                  e.from == e.to
                      ? '$lower ${e.from}'
                      : '$lower ${e.from}–${e.to}',
                ),
              ),
              Text(
                '+${e.count}',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      if (rows.length > 5)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('diaryAll'),
            onPressed: () => setState(() => _allDiary = !_allDiary),
            child: Text(
              _allDiary ? 'Свернуть' : 'Весь дневник (${rows.length})',
            ),
          ),
        ),
    ];
  }
}

class _EpisodeSheet extends StatefulWidget {
  final String title;
  final EpisodeMark mark;
  final bool watched;
  final bool readOnly;
  const _EpisodeSheet({
    required this.title,
    required this.mark,
    required this.watched,
    required this.readOnly,
  });

  @override
  State<_EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<_EpisodeSheet> {
  late int _rating = widget.mark.rating;
  late bool _filler = widget.mark.filler;
  late final _note = TextEditingController(text: widget.mark.note);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  EpisodeMark get _mark =>
      EpisodeMark(rating: _rating, filler: _filler, note: _note.text.trim());

  @override
  Widget build(BuildContext context) {
    final ro = widget.readOnly;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          12 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (var r = 1; r <= 10; r++)
                  ChoiceChip(
                    key: Key('epRate_$r'),
                    label: Text('$r'),
                    selected: _rating == r,
                    selectedColor: episodeColor(r).withValues(alpha: 0.6),
                    onSelected: ro
                        ? null
                        : (_) => setState(() => _rating = _rating == r ? 0 : r),
                  ),
              ],
            ),
            SwitchListTile(
              key: const Key('epFiller'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Филлер'),
              value: _filler,
              onChanged: ro ? null : (v) => setState(() => _filler = v),
            ),
            TextField(
              key: const Key('epNote'),
              controller: _note,
              readOnly: ro,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: 'Заметка',
                hintText: 'лучший бой, тут умер…',
              ),
            ),
            const SizedBox(height: 12),
            if (!ro)
              Row(
                children: [
                  if (!widget.watched)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('epWatchTo'),
                        icon: const Icon(Icons.done_all),
                        label: const Text('Досюда'),
                        onPressed: () => Navigator.pop(context, (_mark, true)),
                      ),
                    ),
                  if (!widget.watched) const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const Key('epSave'),
                      onPressed: () => Navigator.pop(context, (_mark, false)),
                      child: const Text('Сохранить'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _FillerDialog extends StatefulWidget {
  final int count;
  const _FillerDialog({required this.count});

  @override
  State<_FillerDialog> createState() => _FillerDialogState();
}

class _FillerDialogState extends State<_FillerDialog> {
  final _from = TextEditingController();
  final _to = TextEditingController();

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  (int, int, bool)? _range(bool on) {
    final a = int.tryParse(_from.text.trim()) ?? 0;
    final b = int.tryParse(_to.text.trim()) ?? a;
    if (a <= 0 || b < a) return null;
    return (a, b.clamp(a, a + 2000), on);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Филлеры'),
    content: Row(
      children: [
        Expanded(
          child: TextField(
            key: const Key('fillerFrom'),
            controller: _from,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'С'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            key: const Key('fillerTo'),
            controller: _to,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'По'),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        key: const Key('fillerOff'),
        onPressed: () => Navigator.pop(context, _range(false)),
        child: const Text('НЕ ФИЛЛЕРЫ'),
      ),
      TextButton(
        key: const Key('fillerOn'),
        onPressed: () => Navigator.pop(context, _range(true)),
        child: const Text('ФИЛЛЕРЫ'),
      ),
    ],
  );
}
