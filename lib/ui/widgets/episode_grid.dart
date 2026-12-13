import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import 'attachments_view.dart' show EncryptedImage, openImageViewer;
import 'note_multi_picker.dart';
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
    // Parts (seasons, film…) or plain blocks of 50.
    final groups = <({String label, int from, int to})>[
      if (t.hasParts)
        for (final r in t.partRanges)
          if (r.to >= r.from)
            (label: partLabel(t, r.part), from: r.from, to: r.to)
          else
            for (var b = 0; b * _block < count; b++)
              (
                label:
                    '${b * _block + 1}–${((b + 1) * _block).clamp(0, count)}',
                from: b * _block + 1,
                to: ((b + 1) * _block).clamp(0, count),
              ),
    ];
    final blocks = groups.length;
    if (!_opened) {
      _opened = true;
      final at = groups.indexWhere((g) => p.done + 1 <= g.to);
      _open.add(at < 0 ? (blocks - 1).clamp(0, blocks) : at);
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
          if (s.rated > 0 || s.fillers > 0 || emotionCounts(t).isNotEmpty)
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
                  if (emotionCounts(t).isNotEmpty)
                    Text(
                      'чаще всего ${emotionCounts(t).take(3).map((e) => '${e.$1}×${e.$2}').join(' ')}',
                      key: const Key('episodeEmotions'),
                    ),
                ],
              ),
            ),
          for (final (b, g) in groups.indexed) ...[
            if (blocks > 1 || t.hasParts) _blockHeader(b, g, p.done),
            if ((blocks == 1 && !t.hasParts) || _open.contains(b))
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (var i = g.from; i <= g.to; i++)
                    _cell(context, i, i - g.from + 1, p.done, marks[i]),
                ],
              ),
          ],
          if (diary.isNotEmpty) ..._diary(diary, unit),
        ],
      ),
    );
  }

  Widget _blockHeader(int b, ({String label, int from, int to}) g, int done) {
    final from = g.from;
    final to = g.to;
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
            SizedBox(
              width: t.hasParts ? 120 : 70,
              child: Text(
                g.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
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

  Widget _cell(
    BuildContext context,
    int i,
    int shown,
    int done,
    EpisodeMark? m,
  ) {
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
              '$shown',
              style: TextStyle(
                fontSize: shown >= 1000 ? 10 : 12.5,
                fontWeight: r > 0 ? FontWeight.w700 : null,
                color: r > 0 && watched
                    ? Colors.black87
                    : filler
                    ? NColors.textDim
                    : null,
                decoration: filler ? TextDecoration.lineThrough : null,
              ),
            ),
            if (m != null && m.emotions.isNotEmpty)
              Positioned(
                right: -6,
                bottom: -7,
                child: Text(
                  m.emotions.first,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (m != null && m.hasStory)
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
    final word = switch (unit.items) {
      'Главы' => 'Глава',
      'Эпизоды' => 'Эпизод',
      _ => 'Серия',
    };
    final at = partOf(t, i);
    final added = <String>[];
    final r = await showModalBottomSheet<(EpisodeMark, bool)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => EpisodeSheet(
        title: at == null
            ? '$word $i'
            : '${partLabel(t, at.$1.part)} · $word ${at.$2}',
        node: t,
        mark: t.episode(i),
        watched: i <= progressOf(t).done,
        readOnly: widget.viewMode,
        added: added,
      ),
    );
    if (r == null) {
      // Photos added and then thrown away with the sheet.
      for (final id in added) {
        await vault.removeAttachment(t, id);
      }
      return;
    }
    final (mark, watchTo) = r;
    for (final id in added) {
      if (!mark.photos.contains(id)) await vault.removeAttachment(t, id);
    }
    for (final id in t.episode(i).photos) {
      if (!mark.photos.contains(id)) await vault.removeAttachment(t, id);
    }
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
                  partSpan(t, e.from, e.to) ??
                      (e.from == e.to
                          ? '$lower ${e.from}'
                          : '$lower ${e.from}–${e.to}'),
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

/// One episode's card: rating, filler, feelings, what happened, the best
/// moment, a quote, photos and who stood out.
class EpisodeSheet extends StatefulWidget {
  final String title;
  final Node node;
  final EpisodeMark mark;
  final bool watched;
  final bool readOnly;

  /// Photos added while the sheet is open (removed again if not kept).
  final List<String> added;
  const EpisodeSheet({
    super.key,
    required this.title,
    required this.node,
    required this.mark,
    required this.watched,
    required this.readOnly,
    required this.added,
  });

  @override
  State<EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<EpisodeSheet> {
  late int _rating = widget.mark.rating;
  late bool _filler = widget.mark.filler;
  late final _emotions = List.of(widget.mark.emotions);
  late final _photos = List.of(widget.mark.photos);
  late final _people = List.of(widget.mark.people);
  late final _note = TextEditingController(text: widget.mark.note);
  late final _events = TextEditingController(text: widget.mark.events);
  late final _best = TextEditingController(text: widget.mark.best);
  late final _quote = TextEditingController(text: widget.mark.quote);
  late bool _more =
      widget.mark.events.isNotEmpty ||
      widget.mark.best.isNotEmpty ||
      widget.mark.quote.isNotEmpty ||
      widget.mark.photos.isNotEmpty ||
      widget.mark.people.isNotEmpty;

  @override
  void dispose() {
    _note.dispose();
    _events.dispose();
    _best.dispose();
    _quote.dispose();
    super.dispose();
  }

  EpisodeMark get _mark => EpisodeMark(
    rating: _rating,
    filler: _filler,
    note: _note.text.trim(),
    emotions: _emotions,
    events: _events.text.trim(),
    best: _best.text.trim(),
    quote: _quote.text.trim(),
    photos: _photos,
    people: _people,
  );

  Future<void> _ownEmotion() async {
    final t = await promptText(
      context,
      'Своя эмоция',
      hint: 'эмодзи или слово: 🥲, мурашки',
      ok: 'ДОБАВИТЬ',
    );
    final e = t?.trim() ?? '';
    if (e.isEmpty || _emotions.contains(e)) return;
    setState(() => _emotions.add(e));
  }

  Future<void> _addPhotos() async {
    final vault = context.vault;
    final files = await context.services.pickImages();
    for (final f in files) {
      final a = await vault.addFileAttachment(
        widget.node,
        f,
        kind: AttachmentKind.image,
      );
      widget.added.add(a.id);
      _photos.add(a.id);
    }
    if (mounted) setState(() {});
  }

  Future<void> _addPeople() async {
    final vault = context.vault;
    final picked = await pickNotes(
      context,
      vault,
      exclude: widget.node.id,
      already: _people.toSet(),
      kind: PickKind.characters,
      near: widget.node,
    );
    if (picked == null || !mounted) return;
    setState(() => _people.addAll(picked.map((n) => n.id)));
  }

  Widget _text(
    String key,
    TextEditingController c,
    String label,
    String hint, {
    int lines = 1,
  }) => TextField(
    key: Key(key),
    controller: c,
    readOnly: widget.readOnly,
    maxLines: lines + 3,
    minLines: lines,
    textCapitalization: TextCapitalization.sentences,
    decoration: InputDecoration(labelText: label, hintText: hint),
  );

  @override
  Widget build(BuildContext context) {
    final ro = widget.readOnly;
    final vault = context.vault;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          12 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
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
                          : (_) =>
                                setState(() => _rating = _rating == r ? 0 : r),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text('Эмоции', style: dim),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final e in {...episodeEmotions, ..._emotions})
                    FilterChip(
                      key: Key('epEmotion_$e'),
                      label: Text(e, style: const TextStyle(fontSize: 18)),
                      selected: _emotions.contains(e),
                      showCheckmark: false,
                      onSelected: ro
                          ? null
                          : (on) => setState(
                              () => on ? _emotions.add(e) : _emotions.remove(e),
                            ),
                    ),
                  if (!ro)
                    ActionChip(
                      key: const Key('epEmotionOwn'),
                      label: const Text('+'),
                      onPressed: _ownEmotion,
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
              _text(
                'epNote',
                _note,
                'Заметка',
                'коротко: лучший бой, тут умер…',
              ),
              if (!_more)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('epMore'),
                    icon: const Icon(Icons.expand_more),
                    label: const Text('Главное, момент, цитата, фото, герои'),
                    onPressed: () => setState(() => _more = true),
                  ),
                ),
              if (_more) ...[
                _text(
                  'epEvents',
                  _events,
                  'Главное в серии',
                  'что произошло: признание, [[Кагуя]] проиграла…',
                  lines: 2,
                ),
                _text('epBest', _best, 'Лучший момент', 'сцена на крыше'),
                _text('epQuote', _quote, 'Цитата', '«О, как мило»'),
                const SizedBox(height: 10),
                Text('Кто запомнился', style: dim),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final id in _people)
                      if (vault.get(id) case final n?)
                        InputChip(
                          key: Key('epPerson_${n.displayTitle}'),
                          label: Text(n.displayTitle),
                          onPressed: () => openNode(context, n),
                          onDeleted: ro
                              ? null
                              : () => setState(() => _people.remove(id)),
                        ),
                    if (!ro)
                      ActionChip(
                        key: const Key('epAddPerson'),
                        avatar: const Icon(Icons.person_add, size: 16),
                        label: const Text('Персонаж'),
                        onPressed: _addPeople,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('Кадры', style: dim),
                const SizedBox(height: 4),
                SizedBox(
                  height: _photos.isEmpty && ro ? 0 : 84,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final id in _photos)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            key: Key('epPhoto_${_photos.indexOf(id)}'),
                            onTap: () => openImageViewer(
                              context,
                              widget.node,
                              _photos,
                              _photos.indexOf(id),
                            ),
                            onLongPress: ro
                                ? null
                                : () => setState(() => _photos.remove(id)),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: EncryptedImage(
                                attachmentId: id,
                                height: 84,
                              ),
                            ),
                          ),
                        ),
                      if (!ro)
                        InkWell(
                          key: const Key('epAddPhoto'),
                          onTap: _addPhotos,
                          child: Container(
                            width: 84,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: NColors.textDim.withValues(alpha: 0.4),
                              ),
                            ),
                            child: const Icon(Icons.add_photo_alternate),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!ro && _photos.isNotEmpty)
                  Text('Долгое нажатие на кадр — убрать', style: dim),
              ],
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
                          onPressed: () =>
                              Navigator.pop(context, (_mark, true)),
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

/// On a character: episodes where it stood out ("Кто запомнился").
class EpisodeMentions extends StatelessWidget {
  final Node character;
  const EpisodeMentions({super.key, required this.character});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final list = episodesWith(vault.allNotes(), character.id);
    if (list.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('episodeMentions'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Запомнилась в сериях',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          for (final (t, eps) in list)
            InkWell(
              onTap: () => openNode(context, t),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${t.displayTitle}: ',
                        style: TextStyle(color: context.accent),
                      ),
                      TextSpan(
                        text: eps
                            .map((i) {
                              final at = partOf(t, i);
                              return at == null
                                  ? '$i'
                                  : '${partLabel(t, at.$1.part)} ${at.$2}';
                            })
                            .join(', '),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
