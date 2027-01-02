import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../data/vault.dart' show Vault, jsonClone;
import '../../data/episodes.dart';
import '../../data/mentions.dart';
import '../../data/chapter_rows.dart';
import '../../data/chapters_out.dart';
import '../../data/extra_chapters.dart';
import '../chapters_out.dart';
import 'chapter_rows_card.dart';
import 'extra_chapters_row.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show openNode;
import 'attachments_view.dart' show EncryptedImage, openImageViewer;
import 'note_multi_picker.dart';
import 'star_rating.dart';
import 'title_parts_view.dart'
    show PartWipe, askPartWipe, editTitlePart, partIcon, wipeParts;
import 'watch_day.dart';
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

/// "Серия" / "Глава" / "Эпизод" for a title kind.
String episodeWord(Node t) => switch (progressUnits(t.str('kind')).items) {
  'Главы' => 'Глава',
  'Эпизоды' => 'Эпизод',
  _ => 'Серия',
};

/// "2 сезон · серия 5" (or "Серия 5" without parts).
String episodeLabel(Node t, int i) {
  final w = episodeWord(t);
  final at = partOf(t, i);
  return at == null
      ? '$w $i'
      : '${partLabel(t, at.$1.part)} · ${w.toLowerCase()} ${at.$2}';
}

typedef _Group = ({
  String label,
  int from,
  int to,
  TitlePart? part,
  int partIndex,
});

/// Seasons as cards (TV Time / Trakt style): a ring with how much is
/// watched, the season's score, and its episodes as circles — a tap marks
/// one watched, a long press opens its card. Long series without parts are
/// split into blocks of 50. Below: stats, the diary.
class EpisodeGrid extends StatefulWidget {
  /// How parts are shown, per title: 0 in order, 1 by release, 2 by kind.
  static final Map<String, int> views = {};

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

  /// "Смотрел" / "Читал".
  String get _whenWord => isRead(t) ? 'Читал' : 'Смотрел';

  List<_Group> _groups(int count) {
    final parts = t.titleParts;
    if (parts.isNotEmpty) {
      return [
        for (final (i, r) in t.partRanges.indexed)
          (
            label: partLabel(t, r.part),
            from: r.from,
            to: r.to,
            part: r.part,
            partIndex: i,
          ),
      ];
    }
    final blocks = (count / _block).ceil().clamp(1, 1000);
    return [
      for (var b = 0; b < blocks; b++)
        (
          label: blocks == 1
              ? progressUnits(t.str('kind')).items
              : '${b * _block + 1}–${((b + 1) * _block).clamp(0, count)}',
          from: b * _block + 1,
          to: ((b + 1) * _block).clamp(0, count),
          part: null,
          partIndex: -1,
        ),
    ];
  }

  /// The number the first one of a group is shown by; a piece of fifty of a
  /// long title goes on with the count.
  int _first(_Group g) => g.part == null
      ? g.from
      : firstNumber(t, (part: g.part!, from: g.from, to: g.to));

  int get _partsView =>
      EpisodeGrid.views[t.id] ?? context.vault.settings.partsView;

  /// Kept: «ОТМЕНИТЬ» of a message may come after the note was left.
  late Vault _vault;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vault = context.vault;
  }

  Future<void> _save() async {
    if (_vault.isDisposed || _vault.get(t.id) == null) return;
    followTicks(t, _ticked);
    _ticked = tickedChapters(t);
    await _vault.save(t);
    if (mounted) setState(() {});
  }

  static const _kindOrder = ['main', 'film', 'ova', 'other'];

  static String _kindGroup(String kind) => switch (kind) {
    'Сезон' || 'Том' => 'main',
    'Фильм' => 'film',
    'OVA / спешл' => 'ova',
    _ => 'other',
  };

  String _kindTitle(String g) => switch (g) {
    'main' => isRead(t) ? 'Тома' : 'Сезоны',
    'film' => 'Фильмы',
    'ova' => 'OVA и спешлы',
    _ => 'Другое',
  };

  /// Views are worth it when there is more than seasons in a row.
  bool _showViews(List<TitlePart> parts) =>
      parts.length > 1 &&
      parts.map((p) => _kindGroup(p.kind)).toSet().length > 1;

  /// Parts by release: the year of each, the order of the note inside;
  /// null when that is the note's own order (nothing to choose then).
  static List<int>? _yearOrder(List<TitlePart> parts) {
    int year(int i) => int.tryParse(parts[i].year.trim()) ?? 9999;
    final order = List.generate(parts.length, (i) => i)
      ..sort((a, b) {
        final d = year(a).compareTo(year(b));
        return d != 0 ? d : a.compareTo(b);
      });
    for (var i = 0; i < order.length; i++) {
      if (order[i] != i) return order;
    }
    return null;
  }

  /// "Основная история 85% · дополнительно 1 из 4": seasons apart from
  /// films and OVA, skipped episodes not counted.
  String? _storyLine() {
    // The same split as the card above: допы are the parts marked «доп».
    var mainDone = 0, mainTotal = 0;
    for (final r in t.partRanges) {
      if (r.part.extra || r.part.skip || r.to < r.from) continue;
      final p = partProgress(t, r);
      mainDone += p.done;
      mainTotal += p.total;
    }
    final x = extraParts(t);
    if (mainTotal == 0 || x.total == 0) return null;
    final pct = (mainDone * 100 / mainTotal).floor();
    return 'основная история $pct% · допы ${x.done} из ${x.total}';
  }

  /// Parts picked by holding a card (their ids), with a bar below for what
  /// to do with them.
  final _picked = ValueNotifier(<String>{});

  /// «8.5» of each group, by its place: they stand after the 8.
  Map<int, List<ExtraChapter>> _between = const {};
  static double _no(ExtraChapter e) => double.parse(e.chapter!.number);
  ExtraChaptersRow get _row =>
      ExtraChaptersRow(title: t, viewMode: widget.viewMode);

  Map<int, List<ExtraChapter>> _betweenOf(
    List<_Group> groups,
    List<ExtraChapter> extras,
  ) {
    final out = <int, List<ExtraChapter>>{};
    // Counted anew in every volume, a number does not say its place.
    if (lastChapterNumber(t) == 0) return out;
    for (final e in extras) {
      if (!e.between) continue;
      final after = _no(e).floor().clamp(1, 1 << 30);
      final g = groups.indexWhere(
        (g) => g.from <= after && after <= g.to && g.to > g.from,
      );
      if (g >= 0) (out[g] ??= []).add(e);
    }
    for (final l in out.values) {
      l.sort((a, b) => _no(a).compareTo(_no(b)));
    }
    return out;
  }

  PersistentBottomSheetController? _pickBar;

  void _pick(Iterable<String> ids, {bool add = false}) {
    final next = {..._picked.value};
    for (final id in ids) {
      if (add || !next.remove(id)) next.add(id);
    }
    setState(() => _picked.value = next);
    if (next.isEmpty) return _pickBar?.close();
    if (_pickBar != null) return;
    FocusScope.of(context).unfocus();
    final bar = _pickBar = Scaffold.of(context).showBottomSheet(
      enableDrag: false,
      backgroundColor: NColors.bar,
      shape: const RoundedRectangleBorder(),
      (_) => ValueListenableBuilder(
        valueListenable: _picked,
        builder: (context, ids, _) => _pickRow(context, ids),
      ),
    );
    bar.closed.whenComplete(() {
      _pickBar = null;
      if (mounted) setState(() => _picked.value = {});
    });
  }

  @override
  void dispose() {
    // The bar may be closing yet and listens till then.
    final bar = _pickBar;
    if (bar == null) {
      _picked.dispose();
    } else {
      bar.closed.whenComplete(_picked.dispose);
    }
    super.dispose();
  }

  Widget _pickRow(BuildContext context, Set<String> ids) {
    final parts = t.titleParts;
    final mine = parts.where((p) => ids.contains(p.id));
    final back = mine.isNotEmpty && mine.every((p) => p.skip);
    return SafeArea(
      child: Row(
        children: [
          IconButton(
            key: const Key('partsPickOff'),
            tooltip: 'Снять выбор',
            icon: const Icon(Icons.close),
            onPressed: () => _pickBar?.close(),
          ),
          Text('${ids.length}', key: const Key('partsPicked')),
          IconButton(
            key: const Key('partsPickAll'),
            tooltip: 'Выбрать все',
            icon: const Icon(Icons.select_all),
            onPressed: () => _pick([for (final p in parts) p.id], add: true),
          ),
          const Spacer(),
          TextButton(
            key: const Key('partsSkip'),
            onPressed: () => _skipParts(ids, !back),
            child: Text(back ? 'Смотрю' : 'Не смотрю'),
          ),
          TextButton(
            key: const Key('partsDelete'),
            style: TextButton.styleFrom(foregroundColor: NColors.danger),
            child: const Text('Удалить…'),
            onPressed: () async {
              final picked = {...ids};
              final what = await askPartWipe(this.context, t, picked);
              if (what == null || !mounted) return;
              _pickBar?.close();
              await wipeParts(this.context, t, picked, what);
              // The cards are other ones under the same numbers now.
              if (what == PartWipe.parts) _open.clear();
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Future<void> _skipParts(Set<String> ids, bool skip) async {
    final saved = jsonClone(t.data);
    final before = t.titleParts;
    t.titleParts = [
      for (final p in t.titleParts)
        ids.contains(p.id) && !p.soon ? (p..skip = skip) : p,
    ];
    syncSkipped(t, before);
    _pickBar?.close();
    await _save();
    Toasts.instance.show(
      skip ? 'Отмечено «не смотрю»' : 'Снова в списке',
      action: ToastAction('ОТМЕНИТЬ', () async {
        t.data = jsonClone(saved);
        await _save();
      }),
    );
  }

  /// Episodes picked by holding and sliding (first, current); «8.5» is one
  /// of them.
  (num, num)? _sel;
  ExtraChapter? _held;

  Future<void> _endDrag() async {
    final sel = _sel;
    setState(() => _sel = null);
    if (sel == null) return;
    if (sel.$1 == sel.$2) {
      final held = _held;
      return held != null
          ? _row.menu(context, held)
          : _edit(context, sel.$1.toInt());
    }
    final low = sel.$1 < sel.$2 ? sel.$1 : sel.$2;
    final high = sel.$1 < sel.$2 ? sel.$2 : sel.$1;
    final a = low.ceil(), b = high.floor();
    final mid = {
      for (final l in _between.values)
        for (final e in l)
          if (_no(e) >= low && _no(e) <= high) e.chapter!.id,
    };
    if (b < a) {
      final on = chaptersOf(t).any((c) => mid.contains(c.id) && !c.read);
      markChapters(t, mid, on);
      return _save();
    }
    final saved = jsonClone(t.data);
    final all = watchedIn(t, a, b) == b - a + 1;
    String? day;
    if (all) {
      // All of them read already: most often their day is what is wrong.
      final what = episodesText(t, [for (var i = a; i <= b; i++) i]);
      final r = await _dayMenu(what, hasDay: watchSpanOf(t, a, b) != null);
      if (r == null || !mounted) return;
      if (r != 'unwatch') {
        final d = r == 'delete'
            ? ''
            : await askWatchDay(context, read: isRead(t), subtitle: what);
        if (d == null || !mounted) return;
        setWatchDay(t, a, b, d);
        await _save();
        _undoToast('$what — ${d.isEmpty ? 'без даты' : dayLabel(d)}', saved);
        return;
      }
    }
    if (!all && isRead(t)) {
      day = await askWatchDay(context, read: true, subtitle: 'Главы $a–$b');
      if (day == null || !mounted) return;
    }
    if (all) {
      unmarkWatched(t, a, b);
      t.data['ratedSeen'] = true;
    } else {
      markRest(t, a, b, day: day);
    }
    if (mid.isNotEmpty) markChapters(t, mid, !all, day: day);
    await _save();
    Toasts.instance.show(
      '${episodesText(t, [for (var i = a; i <= b; i++) i])} '
      '${all
          ? '— не ${watchWords(t).done}'
          : day == null || day == dayKey(episodeClock())
          ? '✓ · сегодня'
          : '✓'}',
      action: ToastAction('ОТМЕНИТЬ', () async {
        t.data = jsonClone(saved);
        await _save();
      }),
    );
  }

  /// Fillers not watched and not skipped yet.
  List<int> _fillersToSkip(Map<int, EpisodeMark> marks) => [
    for (final e in marks.entries)
      if (e.value.filler && !e.value.skip && !isWatched(t, e.key)) e.key,
  ];

  /// Episodes not to be watched, worked out once per build.
  Set<int> _skippedNow = const {};
  Set<int> _extras = const {};

  /// Ticked as last shown: the chapters themselves follow a change.
  Set<int> _ticked = const {};

  /// How many there are is not known: the circles only give room.
  bool _guess = false;

  @override
  Widget build(BuildContext context) {
    final p = progressOf(t);
    final marks = t.episodeMarks;
    _skippedNow = skippedEpisodes(t);
    _extras = extraEpisodes(t);
    final maxMarked = marks.keys.fold(0, (a, b) => b > a ? b : a);
    _ticked = tickedChapters(t);
    final known = [p.done, maxMarked].reduce((a, b) => a > b ? a : b);
    // The chapters lying here say it themselves.
    final here = lastChapterNumber(t);
    final lying = isRead(t) ? chaptersOf(t).length : 0;
    // A comic of one chapter, shown above already: nothing to count.
    if (lying == 1 &&
        here <= 1 &&
        p.total <= 1 &&
        known <= 1 &&
        !t.hasParts &&
        marks.isEmpty) {
      return const SizedBox.shrink();
    }
    final extras = extraChapters(t);
    // Nothing numbered at all: only circles of their own.
    final bare = p.total == 0 && known == 0 && onlyExtras(t);
    final out = isRead(t) && !t.hasParts ? chaptersOut(t) : 0;
    _out = p.total == 0 ? out : 0;
    _guess = p.total == 0 && lying == 0 && out == 0;
    final count = p.total > 0
        ? p.total
        : out > known && out > here
        ? out
        : here > 0
        ? (here > known ? here : known)
        : lying > 0
        ? (lying > known ? lying : known)
        : known + 12;
    final diary = t.diary;
    if (widget.viewMode &&
        p.done == 0 &&
        marks.isEmpty &&
        diary.isEmpty &&
        lying < 2 &&
        extras.isEmpty) {
      return const SizedBox.shrink();
    }
    final groups = _groups(count);
    _between = bare ? const {} : _betweenOf(groups, extras);
    if (!_opened) {
      _opened = true;
      final next = nextEpisode(t);
      final at = groups.indexWhere((g) => g.to >= g.from && next <= g.to);
      if (at >= 0) _open.add(at);
    }
    final s = episodeStats(t);
    final ext = ratingExtremes(t);
    final unit = progressUnits(t.str('kind')).items;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final avg = partsAverage(t);
    final emotions = emotionCounts(t);
    return Column(
      key: const Key('episodeGrid'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 0, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  t.hasParts
                      ? (isRead(t) ? 'ТОМА' : 'СЕЗОНЫ И ФИЛЬМЫ')
                      : unit.toUpperCase(),
                  key: const Key('titleParts'),
                  style: dim.copyWith(letterSpacing: 0.4),
                ),
              ),
              if (avg > 0)
                Text(
                  'в среднем ${_one(avg)}',
                  key: const Key('partsAvg'),
                  style: TextStyle(color: episodeColor(avg.round())),
                ),
              if (avg > 0 && !widget.viewMode && t.rating != avg.round())
                IconButton(
                  key: const Key('partsAvgToRating'),
                  tooltip: 'Сделать общей оценкой (${avg.round()})',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.north_west, size: 18),
                  onPressed: () async {
                    t.data['rating'] = avg.round();
                    await _save();
                  },
                ),
              // Of chapters nobody speaks so.
              if (!widget.viewMode && (!isRead(t) || s.fillers > 0))
                IconButton(
                  key: const Key('markFillers'),
                  tooltip: 'Отметить филлеры',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.layers_clear, size: 20),
                  onPressed: () => _fillers(context, count),
                ),
            ],
          ),
        ),
        if (_showViews(t.titleParts))
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (v, key, label) in [
                  (0, 'partsByOrder', 'По порядку'),
                  if (_yearOrder(t.titleParts) != null)
                    (1, 'partsByYear', 'По выходу'),
                  (2, 'partsByKind', 'По типу'),
                ])
                  ChoiceChip(
                    key: Key(key),
                    label: Text(label, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    // «По выходу» left out: its cards are «По порядку».
                    selected:
                        _partsView == v ||
                        (v == 0 &&
                            _partsView == 1 &&
                            _yearOrder(t.titleParts) == null),
                    onSelected: (_) {
                      setState(() => EpisodeGrid.views[t.id] = v);
                      // The choice stays for every title, after a restart
                      // too.
                      final app = context.app;
                      if (app.vault.settings.partsView != v) {
                        app.updateSettings(
                          app.vault.settings.copyWith(partsView: v),
                        );
                      }
                    },
                  ),
              ],
            ),
          ),
        if (_storyLine() case final line?)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              line,
              key: const Key('storyLine'),
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ),
        if (!bare)
          if (_inRows)
            _rows(context, count, marks)
          else
            ..._cards(context, groups, marks),
        // A comic that is here whole needs no count from elsewhere.
        if (isRead(t) &&
            !t.hasParts &&
            p.total == 0 &&
            !widget.viewMode &&
            !hereIsAll(t))
          _outLine(context),
        if (extras.isNotEmpty || isRead(t) && !t.hasParts)
          ExtraChaptersRow(
            title: t,
            viewMode: widget.viewMode,
            but: {
              for (final l in _between.values)
                for (final e in l) e.id,
            },
          ),
        if (!widget.viewMode && !bare)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('addPart'),
              icon: const Icon(Icons.playlist_add),
              label: Text(
                isRead(t)
                    ? (t.hasParts ? 'Том, спешл…' : 'Разделить на тома')
                    : t.hasParts
                    ? 'Сезон, фильм, OVA…'
                    : 'Разделить на сезоны (фильм, OVA…)',
              ),
              onPressed: () => editTitlePart(context, t, -1),
            ),
          ),
        if (s.rated > 0 ||
            s.fillers > 0 ||
            emotions.isNotEmpty ||
            skippedLeft(t) > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Wrap(
              spacing: 10,
              runSpacing: 2,
              children: [
                if (s.rated > 0)
                  Text(
                    'по ${isRead(t) ? 'главам' : 'сериям'} ${s.avg.toStringAsFixed(1)} · оценено ${s.rated}',
                    key: const Key('episodeAvg'),
                  ),
                if (ext.best case (final r, final eps))
                  Text(
                    '${eps.length == 1 ? 'лучшая' : 'лучшие'} ★$r: '
                    '${episodesText(t, eps)}',
                    key: const Key('episodeBest'),
                    style: TextStyle(color: episodeColor(10)),
                  ),
                if (ext.worst case (final r, final eps))
                  Text(
                    '${eps.length == 1 ? 'худшая' : 'худшие'} ★$r: '
                    '${episodesText(t, eps)}',
                    key: const Key('episodeWorst'),
                    style: TextStyle(color: episodeColor(1)),
                  ),
                if (s.fillers > 0) Text('филлеров ${s.fillers}', style: dim),
                if (skippedLeft(t) case final n when n > 0)
                  Text(
                    'не смотрю $n',
                    key: const Key('skippedCount'),
                    style: dim,
                  ),
                if (!widget.viewMode && _fillersToSkip(marks).isNotEmpty)
                  InkWell(
                    key: const Key('skipFillers'),
                    onTap: () async {
                      for (final i in _fillersToSkip(marks)) {
                        setSkipped(t, i, i, true);
                      }
                      await _save();
                    },
                    child: Text(
                      'не смотреть филлеры',
                      style: TextStyle(
                        color: context.accent,
                        fontSize: 12,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                if (emotions.isNotEmpty)
                  Text(
                    'чаще всего ${emotions.take(3).map((e) => '${e.$1}×${e.$2}').join(' ')}',
                    key: const Key('episodeEmotions'),
                  ),
                if (s.rated > 0 || emotions.isNotEmpty)
                  InkWell(
                    key: const Key('episodeFilter'),
                    onTap: () => _filterSheet([for (final e in emotions) e.$1]),
                    child: Text(
                      isRead(t) ? 'подборка глав' : 'подборка серий',
                      style: TextStyle(
                        color: context.accent,
                        fontSize: 12,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (diary.isNotEmpty || t.titleParts.any((p) => p.rewatches.isNotEmpty))
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
            decoration: BoxDecoration(
              color: NColors.panel,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _diary(diary, unit),
            ),
          ),
      ],
    );
  }

  /// Chapters of a title still going on that are out by now; 0 = not known.
  int _out = 0;
  bool _asking = false;

  /// How many are out, where it is from, and how to learn or type it.
  Widget _outLine(BuildContext context) {
    final at = chaptersOutAt(t), by = chaptersOutBy(t);
    return Padding(
      key: const Key('chaptersOut'),
      padding: const EdgeInsets.fromLTRB(4, 6, 0, 0),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _out > 0
                ? [
                    'Вышло глав: $_out',
                    if (by.isNotEmpty) by,
                    if (at != null) dayLabel(dayKey(at)),
                  ].join(' · ')
                : 'Сколько глав вышло, пока неизвестно',
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
          TextButton(
            key: const Key('chaptersOutLearn'),
            onPressed: _asking
                ? null
                : () async {
                    setState(() => _asking = true);
                    await learnChaptersOut(context, t);
                    if (mounted) setState(() => _asking = false);
                  },
            child: Text(
              _asking
                  ? 'Узнаю…'
                  : _out > 0
                  ? 'Обновить'
                  : 'Узнать',
            ),
          ),
          TextButton(
            key: const Key('chaptersOutType'),
            onPressed: () async {
              await typeChaptersOut(context, t);
              if (mounted) setState(() {});
            },
            child: const Text('Вписать'),
          ),
        ],
      ),
    );
  }

  /// Part cards; a season in parts gets a header and its cours under it.
  List<Widget> _cards(
    BuildContext context,
    List<_Group> groups,
    Map<int, EpisodeMark> marks,
  ) {
    final parts = t.titleParts;
    if (parts.length != groups.length) {
      return [for (final (i, g) in groups.indexed) _card(context, i, g, marks)];
    }
    final view = _showViews(parts) ? (_partsView) : 0;
    if (view == 1) {
      if (_yearOrder(parts) case final order?) {
        return [for (final i in order) _card(context, i, groups[i], marks)];
      }
    }
    if (view == 2) {
      // By kind: seasons, films, OVA… each with how many are done.
      final out = <Widget>[];
      for (final kind in _kindOrder) {
        final idx = [
          for (var i = 0; i < parts.length; i++)
            if (_kindGroup(parts[i].kind) == kind) i,
        ];
        if (idx.isEmpty) continue;
        final done = idx.where((i) {
          final p = partProgress(t, t.partRanges[i]);
          return p.total > 0 && p.done >= p.total;
        }).length;
        out.add(
          Padding(
            key: Key('kindGroup_$kind'),
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: Text(
              '${_kindTitle(kind).toUpperCase()} · $done из ${idx.length}',
              style: TextStyle(
                color: NColors.textDim,
                fontSize: 12,
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
        for (final i in idx) {
          out.add(_card(context, i, groups[i], marks));
        }
      }
      return out;
    }
    final out = <Widget>[];
    for (final (a, b) in seasonRuns(parts)) {
      if (b == a) {
        out.add(_card(context, a, groups[a], marks));
        continue;
      }
      final from = groups[a].from, to = groups[b].to;
      final n = to - from + 1;
      final w = watchedIn(t, from, to);
      final unit = progressUnits(t.str('kind')).itemsShort;
      out.add(
        GestureDetector(
          key: Key('seasonGroup_$a'),
          behavior: HitTestBehavior.opaque,
          // Held: the whole season with all its cours.
          onLongPress: widget.viewMode
              ? null
              : () => _pick([
                  for (var i = a; i <= b; i++) parts[i].id,
                ], add: true),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: Row(
              children: [
                Icon(Icons.layers, size: 18, color: context.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        seasonTitle(parts, parts[a]),
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        [
                          '${b - a + 1} части',
                          if (n > 0) '$n $unit',
                          if (n > 0 && w >= n)
                            'всё ${watchWords(t).done}'
                          else if (w > 0)
                            '${isRead(t) ? 'читаю' : 'смотрю'}, $w из $n',
                        ].join(' · '),
                        style: TextStyle(color: NColors.textDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      for (var i = a; i <= b; i++) {
        out.add(
          Container(
            margin: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.accent.withValues(alpha: 0.4),
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.only(left: 8),
            child: _card(context, i, groups[i], marks),
          ),
        );
      }
    }
    return out;
  }

  String _short(int i) {
    final at = partOf(t, i);
    return at == null ? '$i' : '${partLabel(t, at.$1.part)} ${at.$2}';
  }

  Widget _card(
    BuildContext context,
    int b,
    _Group g,
    Map<int, EpisodeMark> marks,
  ) {
    final n = g.to - g.from + 1;
    final w = n > 0 ? watchedIn(t, g.from, g.to) : 0;
    // Skipped and not watched: out of what is left to watch.
    var sk = 0;
    for (var i = g.from; i <= g.to; i++) {
      if (_skippedNow.contains(i) && !isWatched(t, i)) sk++;
    }
    final all = n > 0 && w >= n - sk && (w > 0 || sk < n);
    final mid = _between[b] ?? const <ExtraChapter>[];
    final left = [
      for (final e in mid)
        if (!e.read) e.chapter!.number,
    ];
    final open = _open.contains(b);
    final ro = widget.viewMode;
    final part = g.part;
    final single = n == 1;
    final accent = context.accent;
    final soon = part?.ahead(episodeClock()) ?? false;
    final sub = soon
        ? [
            if (part!.kind != 'Сезон') part.kind,
            if (part.expected.isNotEmpty && part.out.isNotEmpty)
              'выйдет ${part.expected}'
            else if (part.year.isNotEmpty)
              'ожидается в ${part.year}'
            else
              'дата выхода пока неизвестна',
          ].join(' · ')
        : [
            if (part != null && part.year.isNotEmpty) part.year,
            if (part != null && part.kind != 'Сезон') part.kind,
            if (n > 1 && (part != null || !_guess))
              '$n ${progressUnits(t.str('kind')).itemsShort}',
            if (n <= 0 || (part == null && _guess))
              isRead(t)
                  ? 'сколько глав — не указано'
                  : 'сколько серий — не указано',
            if ((part != null && part.skip) || (n > 0 && sk >= n))
              'не смотрю'
            else if (all)
              single ? watchWords(t).done : 'всё ${watchWords(t).done}'
            else if (w > 0)
              part == null && _guess
                  ? '${watchWords(t).done} $w'
                  : '${isRead(t) ? 'читаю' : 'смотрю'}, $w из ${n - sk}'
            else if (n > 0 && part != null && _extras.contains(g.from))
              'доп · можно потом'
            else if (n > 0)
              isRead(t)
                  ? ((mangaPlace(t)?.page ?? 0) > 0 &&
                            nextEpisode(t) >= g.from &&
                            nextEpisode(t) <= g.to
                        ? 'начато'
                        : 'не начато')
                  : 'не начат',
            if (all && left.isNotEmpty) 'осталась ${left.join(', ')}',
            if (sk > 0 && sk < n) 'не смотрю $sk',
            if (part != null && part.rewatches.isNotEmpty)
              '${_whenWord.toLowerCase()} ${part.rewatches.length + 1} раза',
            if (part != null && part.note.isNotEmpty) part.note,
          ].join(' · ');
    final score = part == null
        ? 0.0
        : partScore(t, (part: part, from: g.from, to: g.to));
    Widget ring() => SizedBox(
      width: 42,
      height: 42,
      child: soon
          ? CircleAvatar(
              backgroundColor: NColors.background,
              child: Icon(Icons.schedule, color: NColors.textDim),
            )
          : all
          ? CircleAvatar(
              backgroundColor: NColors.ok,
              child: const Icon(Icons.check, color: Colors.black87),
            )
          : Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: n - sk > 0 ? (w / (n - sk)).clamp(0.0, 1.0) : 0,
                  strokeWidth: 3.5,
                  color: accent,
                  backgroundColor: NColors.background,
                ),
                if (single || n <= 0)
                  Icon(
                    partIcon(part?.kind ?? (isRead(t) ? 'Том' : 'Сезон')),
                    size: 18,
                  )
                else
                  Text(
                    part == null && _guess ? '$w' : '$w/$n',
                    style: TextStyle(
                      fontSize: n >= 100 ? 9 : 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
    );
    final poster = part?.poster ?? '';
    final hasPoster =
        poster.isNotEmpty && t.attachments.any((a) => a.id == poster);
    Widget thumb() => SizedBox(
      key: Key('partPoster_$b'),
      width: 44,
      height: 62,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: EncryptedImage(
              attachmentId: poster,
              fit: BoxFit.cover,
              cacheWidth: 132,
            ),
          ),
          if (n > 0 && !all)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(6),
                ),
                child: LinearProgressIndicator(
                  value: n - sk > 0 ? (w / (n - sk)).clamp(0.0, 1.0) : 0,
                  minHeight: 4,
                  color: accent,
                  backgroundColor: Colors.black54,
                ),
              ),
            ),
          if (all)
            const Positioned(
              right: 2,
              top: 2,
              child: CircleAvatar(
                radius: 9,
                backgroundColor: NColors.ok,
                child: Icon(Icons.check, size: 13, color: Colors.black87),
              ),
            ),
        ],
      ),
    );
    final picking = _picked.value.isNotEmpty;
    final picked = part != null && _picked.value.contains(part.id);
    final card = Container(
      key: Key('epBlock_$b'),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      foregroundDecoration: picked
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent, width: 2),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: Key('season_$b'),
            borderRadius: BorderRadius.circular(10),
            // A tap opens the part; the arrow shows its episodes.
            onLongPress: ro || part == null ? null : () => _pick([part.id]),
            onTap: picking && part != null
                ? () => _pick([part.id])
                : ro || part == null
                ? (single || n <= 0 || soon
                      ? null
                      : () => setState(
                          () => open ? _open.remove(b) : _open.add(b),
                        ))
                : () => editTitlePart(context, t, g.partIndex),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
              child: Row(
                children: [
                  if (picking && part != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Icon(
                        picked
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: picked ? accent : NColors.textDim,
                      ),
                    ),
                  if (hasPoster) thumb() else ring(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          g.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (sub.isNotEmpty)
                          Text(
                            sub,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: NColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (soon)
                    Padding(
                      key: Key('partSoon_$b'),
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        'Анонс',
                        style: TextStyle(
                          color: context.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else if (part != null)
                    InkWell(
                      key: Key('seasonRate_$b'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: ro ? null : () => _rateSeason(g),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.star_rounded,
                              size: 18,
                              color: score > 0
                                  ? NColors.yellow
                                  : NColors.textDim,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              score > 0 ? _one(score) : '—',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: score > 0
                                    ? (part.rating > 0
                                          ? NColors.yellow
                                          : episodeColor(score.round()))
                                    : NColors.textDim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (single && !soon)
                    IconButton(
                      key: Key('seasonCheck_$b'),
                      tooltip: all ? watchWords(t).didNot : watchWords(t).did,
                      // A tick on a one-episode part takes it off right
                      // away («ОТМЕНИТЬ» in the toast); its card is a tap
                      // on the row.
                      onPressed: ro
                          ? null
                          : () => isWatched(t, g.from)
                                ? _unwatch(g.from)
                                : _tap(g.from),
                      icon: Icon(
                        all ? Icons.check_circle : Icons.check_circle_outline,
                        color: all ? NColors.ok : null,
                      ),
                    )
                  else if (n > 0 && !soon)
                    IconButton(
                      key: Key('seasonOpen_$b'),
                      tooltip: open
                          ? 'Свернуть'
                          : progressUnits(t.str('kind')).items,
                      onPressed: () =>
                          setState(() => open ? _open.remove(b) : _open.add(b)),
                      icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                    ),
                ],
              ),
            ),
          ),
          if (open && n > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, c) {
                      final per = (c.maxWidth / 52).floor().clamp(4, 12);
                      final size = c.maxWidth / per - 6;
                      final first = _first(g);
                      final row = <Object>[
                        for (var i = g.from; i <= g.to; i++) ...[
                          if (i == g.from)
                            for (final e in mid)
                              if (_no(e) < i) e,
                          i,
                          for (final e in mid)
                            if (_no(e) > i && _no(e) < i + 1) e,
                        ],
                      ];
                      // The episode under a finger, by the grid's layout.
                      Object at(Offset p) {
                        final col = (p.dx / (c.maxWidth / per)).floor().clamp(
                          0,
                          per - 1,
                        );
                        final down = (p.dy / (size + 8)).floor().clamp(0, 9999);
                        return row[(down * per + col).clamp(0, row.length - 1)];
                      }

                      final wrap = Wrap(
                        spacing: 6,
                        runSpacing: 8,
                        children: [
                          for (final x in row)
                            if (x case final int i)
                              _cell(
                                context,
                                i,
                                i - g.from + first,
                                marks[i],
                                size,
                              )
                            else if (x case final ExtraChapter e)
                              _cellOf(context, e, size),
                        ],
                      );
                      if (ro) return wrap;
                      // Hold and slide over episodes: all of them at once.
                      // Hold without sliding: the episode's card.
                      return GestureDetector(
                        key: Key('epDrag_$b'),
                        onLongPressStart: (d) {
                          final x = at(d.localPosition);
                          HapticFeedback.selectionClick();
                          _held = x is ExtraChapter ? x : null;
                          final i = x is ExtraChapter ? _no(x) : x as int;
                          setState(() => _sel = (i, i));
                        },
                        onLongPressMoveUpdate: (d) {
                          final x = at(d.localPosition);
                          final i = x is ExtraChapter ? _no(x) : x as int;
                          if (_sel != null && _sel!.$2 != i) {
                            HapticFeedback.selectionClick();
                            setState(() => _sel = (_sel!.$1, i));
                          }
                        },
                        onLongPressEnd: (_) => _endDrag(),
                        onLongPressCancel: () => setState(() => _sel = null),
                        child: wrap,
                      );
                    },
                  ),
                  if (!ro) ..._foot(b, g, n: n, w: w, all: all, left: left),
                ],
              ),
            ),
        ],
      ),
    );
    // Skipped (a recap…): there, but out of the way; an extra not
    // started — a little.
    return part != null && part.skip
        ? Opacity(opacity: 0.55, child: card)
        : part != null && w == 0 && _extras.contains(g.from)
        ? Opacity(opacity: 0.75, child: card)
        : card;
  }

  /// Under the circles: how it works, when it was watched, all at once.
  List<Widget> _foot(
    int b,
    _Group g, {
    required int n,
    required int w,
    required bool all,
    required List<String> left,
  }) {
    final part = g.part;
    return [
      const SizedBox(height: 8),
      // How it works, until something here is marked.
      if (w == 0)
        Text(
          'Касание — ${watchWords(t).done} · удержание — оценка и заметка · '
          'удержать и провести — несколько сразу',
          key: const Key('gridHint'),
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
      const SizedBox(height: 6),
      if (w > 0)
        Row(
          children: [
            Expanded(
              child: Text(switch (watchSpanOf(t, g.from, g.to)) {
                (final a, final b) when a == b => '$_whenWord: ${dayLabel(a)}',
                (final a, final b) when a.length == 10 && b.length == 10 =>
                  '$_whenWord: ${dayLabel(a)} – ${dayLabel(b)}',
                (final a, final b) => '$_whenWord: ${spanLabel(a, b)}',
                _ => '${watchWords(t).when} — не указано',
              }, style: TextStyle(color: NColors.textDim, fontSize: 13)),
            ),
            TextButton.icon(
              key: Key('seasonWhen_$b'),
              icon: const Icon(Icons.event, size: 18),
              label: Text(watchWords(t).when),
              onPressed: () => _when(g),
            ),
          ],
        ),
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              key: Key('seasonAll_$b'),
              icon: Icon(
                all && left.isEmpty ? Icons.remove_done : Icons.done_all,
              ),
              label: Text(
                all && left.isEmpty
                    ? 'Снять отметки'
                    : part == null
                    // Only this block, or a guess: say which.
                    ? (_guess || g.label.contains('–')
                          ? 'Отметить ${g.from}–${g.to}'
                          : 'Отметить все')
                    : 'Весь сезон',
              ),
              onPressed: () async {
                final off = all && left.isEmpty;
                if (off) {
                  unmarkWatched(t, g.from, g.to);
                } else {
                  String? day;
                  if (n - w >= 3) {
                    day = await askWatchDay(
                      context,
                      subtitle:
                          '${g.label}: ${n - w} '
                          '${progressUnits(t.str('kind')).itemsShort}',
                    );
                    if (day == null) return;
                  }
                  markRest(t, g.from, g.to, day: day);
                }
                if (part == null) {
                  readBetween(t, g.from, g.to, !off);
                }
                await _save();
              },
            ),
          ),
          if (part != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                key: Key('part_${g.partIndex}'),
                icon: const Icon(Icons.edit, size: 18),
                label: const Text('Изменить'),
                onPressed: () => editTitlePart(context, t, g.partIndex),
              ),
            ),
          ],
        ],
      ),
    ];
  }

  /// The date of a part (or of its watched episodes), without unmarking:
  /// the diary lines for it are replaced, not added.
  Future<void> _when(_Group g) async {
    var from = g.from, to = g.to;
    // Only part of it seen: the date is for what was seen.
    while (from <= to && !isWatched(t, from)) {
      from++;
    }
    while (to >= from && !isWatched(t, to)) {
      to--;
    }
    if (to < from) return;
    final all = from == g.from && to == g.to;
    final d = await askWatchDay(
      context,
      subtitle: all
          ? g.label
          : '${g.label}: ${from - g.from + _first(g)}–${to - g.from + _first(g)}',
    );
    if (d == null || !mounted) return;
    setDayOfWatched(t, from, to, d);
    await _save();
  }

  Future<void> _rateSeason(_Group g) async {
    final part = g.part!;
    final eps = partEpisodeAvg(t, (part: part, from: g.from, to: g.to));
    final v = await pickRating(
      context,
      title: g.label,
      subtitle: eps > 0
          ? 'по ${isRead(t) ? 'главам' : 'сериям'} — ${_one(eps)}'
          : null,
      value: part.rating,
    );
    if (v == null || !mounted) return;
    final list = t.titleParts;
    list[g.partIndex].rating = v;
    t.titleParts = list;
    await _save();
  }

  /// Episodes by score and emotion; a tap opens the episode's card.
  Future<void> _filterSheet(List<String> emotions) async {
    (int, int)? score;
    String? emotion;
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final eps = filterEpisodes(t, score: score, emotion: emotion);
          final marks = t.episodeMarks;
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.7,
            maxChildSize: 0.95,
            builder: (c, scroll) => ListView(
              key: const Key('episodeFilterList'),
              controller: scroll,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final e in episodeScoreRanges.entries)
                      ChoiceChip(
                        key: Key('epScore_${e.key}'),
                        label: Text(e.key),
                        selected: score == e.value,
                        onSelected: (_) => set(
                          () => score = score == e.value ? null : e.value,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final e in emotions)
                      ChoiceChip(
                        key: Key('epEmotion_$e'),
                        label: Text(e),
                        selected: emotion == e,
                        onSelected: (_) =>
                            set(() => emotion = emotion == e ? null : e),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    eps.isEmpty
                        ? (isRead(t) ? 'Таких глав нет' : 'Таких серий нет')
                        : '${isRead(t) ? 'Глав' : 'Серий'}: ${eps.length}',
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                for (final i in eps)
                  ListTile(
                    key: Key('epFound_$i'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: marks[i]!.rating > 0
                        ? Text(
                            '★${marks[i]!.rating}',
                            style: TextStyle(
                              color: episodeColor(marks[i]!.rating),
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                    title: Text(episodeLabel(t, i)),
                    subtitle: Text(
                      [
                        marks[i]!.emotions.join(' '),
                        marks[i]!.best,
                        marks[i]!.note,
                      ].where((x) => x.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(c, i),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (picked != null && mounted) await _edit(context, picked);
  }

  /// Tap: an unwatched episode is marked; a watched one opens its card
  /// (unmarking by a stray tap lost its day and had to be redone).
  Future<void> _tap(int i) async {
    // Watched, or not to be watched: its card (to undo it there).
    if (isWatched(t, i) || skippedEpisodes(t).contains(i)) {
      return _edit(context, i);
    }
    return _toggle(i);
  }

  /// Not watched any more, with «ОТМЕНИТЬ» for a few seconds.
  Future<void> _unwatch(int i) async {
    final saved = jsonClone(t.data);
    toggleWatched(t, i);
    // Unmarked on purpose: its rating no longer marks it again.
    t.data['ratedSeen'] = true;
    await _save();
    Toasts.instance.show(
      '${episodeLabel(t, i)} — не ${watchWords(t).done}',
      action: ToastAction('ОТМЕНИТЬ', () async {
        t.data = jsonClone(saved);
        await _save();
      }),
    );
  }

  Future<void> _toggle(int i) async {
    final gap = toggleWatched(t, i);
    // Out of order it has no diary line yet: today, as the toast says.
    if (isWatched(t, i) && watchDayOf(t, i, i) == null) {
      setWatchDay(t, i, i, dayKey(episodeClock()));
    }
    await _save();
    if (!mounted || !isWatched(t, i)) return;
    final nav = Navigator.of(context);
    // Films, OVA, specials stand apart: no "the ones before too?".
    final kind = partOf(t, i)?.$1.part.kind ?? 'Сезон';
    if (gap != null && kind == 'Сезон') {
      final (a, b) = gap;
      final what = a == b ? _short(a) : '${_short(a)}–${_short(b)}';
      Toasts.instance.show(
        '${episodeLabel(t, i)} ✓ — отметить и пропущенные ($what)?',
        action: ToastAction('ДА', () async {
          if (!nav.mounted) return;
          // They were hardly all watched today: the day is asked.
          final d = await askWatchDay(
            nav.context,
            read: isRead(t),
            subtitle: a == b ? episodeLabel(t, a) : what,
          );
          if (d == null) return;
          markRest(t, a, b, day: d);
          await _save();
        }),
      );
      return;
    }
    // Marked for today: another day is one tap away.
    Toasts.instance.show(
      '${episodeLabel(t, i)} ✓ · сегодня',
      action: ToastAction('ДРУГОЙ ДЕНЬ', () async {
        if (!nav.mounted) return;
        final d = await askWatchDay(nav.context, subtitle: episodeLabel(t, i));
        if (d == null) return;
        setWatchDay(t, i, i, d);
        await _save();
      }),
    );
  }

  /// «8.5» in its place after the 8, for the same touches.
  Widget _cellOf(BuildContext context, ExtraChapter e, double size) {
    final accent = context.accent, sel = _sel, x = _no(e);
    final picked =
        sel != null &&
        x >= (sel.$1 < sel.$2 ? sel.$1 : sel.$2) &&
        x <= (sel.$1 < sel.$2 ? sel.$2 : sel.$1);
    return GestureDetector(
      key: Key('extra_${e.id}'),
      onTap: widget.viewMode
          ? null
          : () async {
              readExtraChapter(t, e, !e.read);
              await _save();
            },
      onLongPress: widget.viewMode ? () => _row.edit(context, e) : null,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: e.read ? accent.withValues(alpha: 0.18) : NColors.background,
          border: Border.all(
            color: picked
                ? NColors.yellow
                : e.read
                ? accent
                : NColors.textDim.withValues(alpha: 0.35),
            width: picked ? 3 : 1.5,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              e.chapter!.number,
              maxLines: 1,
              style: TextStyle(
                fontSize: e.chapter!.number.length > 4 ? 10 : 13,
                fontWeight: e.read ? FontWeight.w700 : null,
                color: e.read ? accent : null,
              ),
            ),
            if (e.mark.rating > 0)
              Text(
                '★${e.mark.rating}',
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1,
                  color: episodeColor(e.mark.rating),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cell(
    BuildContext context,
    int i,
    int shown,
    EpisodeMark? m,
    double size,
  ) {
    final watched = isWatched(t, i);
    final next = !watched && i == nextEpisode(t);
    final r = m?.rating ?? 0;
    final filler = m?.filler ?? false;
    final accent = context.accent;
    final skipped = !watched && _skippedNow.contains(i);
    final sel = _sel;
    final picked =
        sel != null &&
        i >= (sel.$1 < sel.$2 ? sel.$1 : sel.$2) &&
        i <= (sel.$1 < sel.$2 ? sel.$2 : sel.$1);
    final cell = GestureDetector(
      key: Key('ep_$i'),
      onTap: widget.viewMode ? null : () => _tap(i),
      onLongPress: widget.viewMode ? () => _edit(context, i) : null,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: watched
              ? accent.withValues(alpha: filler ? 0.08 : 0.18)
              : NColors.background,
          border: Border.all(
            color: picked
                ? NColors.yellow
                : watched || next
                ? accent
                : NColors.textDim.withValues(alpha: 0.35),
            width: picked ? 3 : (next ? 2.5 : 1.5),
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$shown',
                  style: TextStyle(
                    fontSize: shown >= 1000 ? 10 : 14,
                    fontWeight: watched ? FontWeight.w700 : null,
                    color: watched
                        ? accent
                        : filler
                        ? NColors.textDim
                        : null,
                    decoration: filler ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (r > 0)
                  Text(
                    '★$r',
                    style: TextStyle(
                      fontSize: 9.5,
                      height: 1,
                      color: episodeColor(r),
                    ),
                  ),
              ],
            ),
            if (m != null && m.emotions.isNotEmpty)
              Positioned(
                right: -5,
                top: -7,
                // All chosen feelings, not only the first; smaller when several.
                child: Text(
                  m.emotions.take(3).join(),
                  style: TextStyle(fontSize: m.emotions.length > 1 ? 10.5 : 13),
                ),
              ),
            if (m != null && m.hasStory)
              Positioned(
                left: 0,
                top: 0,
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
    return skipped ? Opacity(opacity: 0.35, child: cell) : cell;
  }

  Future<void> _edit(BuildContext context, int i) async {
    final vault = context.vault;
    final added = <String>[];
    final r = await showModalBottomSheet<(EpisodeMark, bool?)>(
      context: context,
      isScrollControlled: true,
      // A slip of the finger must not take the words along.
      enableDrag: false,
      builder: (_) => EpisodeSheet(
        title: episodeLabel(t, i),
        node: t,
        mark: t.episode(i),
        watched: isWatched(t, i),
        readOnly: widget.viewMode,
        added: added,
        onLock: (m) {
          m.seen = t.episode(i).seen;
          t.setEpisode(i, m);
          unawaited(vault.save(t));
        },
      ),
    );
    if (r == null) {
      // Photos added and then thrown away with the sheet.
      for (final id in added) {
        await vault.removeAttachment(t, id);
      }
      return;
    }
    final (mark, watched) = r;
    for (final id in added) {
      if (!mark.photos.contains(id)) await vault.removeAttachment(t, id);
    }
    for (final id in t.episode(i).photos) {
      if (!mark.photos.contains(id)) await vault.removeAttachment(t, id);
    }
    final wasSkip = t.episode(i).skip;
    mark.seen = t.episode(i).seen;
    t.setEpisode(i, mark);
    if (wasSkip != mark.skip) refreshDone(t);
    // A rating means it was seen.
    final want = watched ?? (mark.rating > 0 ? true : null);
    if (want == false && isWatched(t, i)) {
      await _unwatch(i);
    } else if (want == true && !isWatched(t, i)) {
      await _toggle(i);
    } else {
      await _save();
    }
  }

  Future<void> _fillers(BuildContext context, int count) async {
    final vault = context.vault;
    final r = await showDialog<FillerPick>(
      context: context,
      builder: (_) => _FillerDialog(count: count),
    );
    if (r == null) return;
    for (final (a, b) in r.ranges) {
      markFillers(t, a, b, r.filler);
      // Not fillers any more: not skipped either.
      if (r.skip || !r.filler) setSkipped(t, a, b, r.skip);
    }
    await vault.save(t);
    if (mounted) setState(() {});
  }

  void _undoToast(String what, Map<String, dynamic> saved) =>
      Toasts.instance.show(
        what,
        action: ToastAction('ОТМЕНИТЬ', () async {
          t.data = jsonClone(saved);
          await _save();
        }),
      );

  /// What to do with watched episodes: 'date', 'delete' (only the day) or
  /// 'unwatch'.
  Future<String?> _dayMenu(
    String what, {
    bool hasDay = true,
  }) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                what,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              key: const Key('diaryDate'),
              leading: const Icon(Icons.edit_calendar),
              title: Text(hasDay ? 'Другой день' : 'Указать день'),
              onTap: () => Navigator.pop(c, 'date'),
            ),
            if (hasDay)
              ListTile(
                key: const Key('diaryDelete'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Убрать только дату'),
                subtitle: Text(
                  isRead(t)
                      ? 'главы останутся прочитанными'
                      : 'серии останутся просмотренными',
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ListTile(
              key: const Key('diaryUnwatch'),
              leading: const Icon(Icons.remove_done),
              title: Text(watchWords(t).didNot),
              subtitle: Text(
                'убрать и снять отметки с этих ${isRead(t) ? 'глав' : 'серий'}',
              ),
              onTap: () => Navigator.pop(c, 'unwatch'),
            ),
          ],
        ),
      ),
    ),
  );

  /// Lines of the diary being picked; null = not picking.
  Set<int>? _lines;

  String _lineText(DiaryEntry e) {
    final one = episodeWord(t).toLowerCase();
    final many = progressUnits(t.str('kind')).items.toLowerCase();
    return (partSpan(t, e.from, e.to) ??
            (e.from == e.to ? '$one ${e.from}' : '$many ${e.from}–${e.to}')) +
        (e.view > 1 ? ' · ${timesLabel(e.view)}' : '');
  }

  /// Another day for lines of the diary, or out of it.
  Future<void> _diaryLines(Set<int> lines) async {
    final list = t.diary;
    final n = lines.fold(0, (a, i) => a + list[i].count);
    final what = lines.length == 1
        ? _lineText(list[lines.first])
        : 'Строк: ${lines.length} · '
              '${isRead(t) ? 'глав' : 'серий'}: $n';
    final r = await _dayMenu(what);
    if (r == null || !mounted) return;
    final saved = jsonClone(t.data);
    var done = 'без даты';
    switch (r) {
      case 'unwatch':
        unwatchDiary(t, lines);
        t.data['ratedSeen'] = true;
        done = 'не ${watchWords(t).done}';
      case 'delete':
        setDiaryDay(t, lines, '');
      default:
        final day = await askWatchDay(
          context,
          title: 'Когда это было?',
          read: isRead(t),
          subtitle: what,
        );
        if (day == null || !mounted) return;
        setDiaryDay(t, lines, day);
        if (day.isNotEmpty) done = dayLabel(day);
    }
    _lines = null;
    await _save();
    _undoToast('$what — $done', saved);
  }

  /// What is read goes in one card, a line for a volume: with ten of them and
  /// more, of five chapters each, cards were a long pillar of almost nothing.
  /// Other orders of the parts are cards as before.
  bool get _inRows {
    if (!isRead(t)) return false;
    final parts = t.titleParts;
    return !parts.any((p) => p.season.isNotEmpty) &&
        (_partsView == 0 || !_showViews(parts));
  }

  Widget _rows(BuildContext context, int count, Map<int, EpisodeMark> marks) {
    final volumes = chapterVolumes(t, count);
    final last = volumes.fold(0, (a, v) => v.to > a ? v.to : a);
    final between = [for (final l in _between.values) ...l];
    final w = last > 0 ? watchedIn(t, 1, last) : 0;
    var sk = 0;
    for (var i = 1; i <= last; i++) {
      if (_skippedNow.contains(i) && !isWatched(t, i)) sk++;
    }
    final parts = t.titleParts;
    num no(Object x) => x is ExtraChapter ? _no(x) : x as int;
    return ChapterRowsCard(
      title: t,
      volumes: volumes,
      guess: _guess && !t.hasParts,
      between: between,
      cell: (i, shown, size) => _cell(context, i, shown, marks[i], size),
      extra: (e, size) => _cellOf(context, e, size),
      picked: _picked.value.isEmpty
          ? null
          : {
              for (final (i, p) in parts.indexed)
                if (_picked.value.contains(p.id)) i,
            },
      onHold: widget.viewMode ? null : (v) => _pick([parts[v.part].id]),
      onName: widget.viewMode
          ? null
          : (what, a, b, v) {
              if (_picked.value.isNotEmpty && v != null && v.part >= 0) {
                _pick([parts[v.part].id]);
              } else {
                unawaited(_nameMenu(what, a, b, v?.part ?? -1));
              }
            },
      drag: widget.viewMode
          ? null
          : (
              start: (x) {
                _held = x is ExtraChapter ? x : null;
                setState(() => _sel = (no(x), no(x)));
              },
              move: (x) {
                if (_sel == null || _sel!.$2 == no(x)) return;
                HapticFeedback.selectionClick();
                setState(() => _sel = (_sel!.$1, no(x)));
              },
              end: _endDrag,
              cancel: () => setState(() => _sel = null),
            ),
      footer: widget.viewMode || last < 1
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _foot(
                0,
                (
                  label: progressUnits(t.str('kind')).items,
                  from: 1,
                  to: last,
                  part: null,
                  partIndex: -1,
                ),
                n: last,
                w: w,
                all: w >= last - sk && (w > 0 || sk < last),
                left: [
                  for (final e in between)
                    if (!e.read) e.chapter!.number,
                ],
              ),
            ),
    );
  }

  /// A volume or ten chapters at once; [part]: the volume's place among the
  /// title's parts, -1 = it is not one.
  Future<void> _nameMenu(String what, int a, int b, int part) async {
    final n = b - a + 1;
    final w = n > 0 ? watchedIn(t, a, b) : 0;
    if (n <= 0 && part >= 0) return editTitlePart(context, t, part);
    ListTile tile(String key, IconData icon, String text, [String? sub]) =>
        ListTile(
          key: Key('name_$key'),
          leading: Icon(icon),
          title: Text(text),
          subtitle: sub == null ? null : Text(sub),
          onTap: () => Navigator.pop(context, key),
        );
    final when = watchSpanOf(t, a, b);
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  what,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text('${watchWords(t).done} $w из $n'),
              ),
              if (w < n)
                tile(
                  'all',
                  Icons.done_all,
                  w == 0 ? 'Прочитано всё' : 'Прочитано и остальное: ${n - w}',
                  'спрошу когда',
                ),
              if (w > 0)
                tile(
                  'when',
                  Icons.edit_calendar,
                  when == null ? 'Указать день' : 'Другой день',
                  when == null
                      ? null
                      : 'сейчас: ${when.$1 == when.$2 ? dayLabel(when.$1) : spanLabel(when.$1, when.$2)}',
                ),
              if (w > 0) tile('off', Icons.remove_done, 'Снять отметки'),
              if (part >= 0) ...[
                tile('rate', Icons.star_outline, 'Оценка тома'),
                tile('edit', Icons.edit_outlined, 'Изменить том'),
              ],
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    final saved = jsonClone(t.data);
    switch (r) {
      case 'rate':
        return _rateSeason(_groups(0)[part]);
      case 'edit':
        return editTitlePart(context, t, part);
      case 'off':
        unmarkWatched(t, a, b);
        t.data['ratedSeen'] = true;
        readBetween(t, a, b, false);
        await _save();
        _undoToast('$what — не прочитано', saved);
      case final all:
        final d = await askWatchDay(context, read: true, subtitle: what);
        if (d == null || !mounted) return;
        if (all == 'all') {
          markRest(t, a, b, day: d);
          readBetween(t, a, b, true);
        } else {
          setDayOfWatched(t, a, b, d);
        }
        await _save();
        _undoToast('$what — ${d.isEmpty ? 'без даты' : dayLabel(d)}', saved);
    }
  }

  List<Widget> _diary(List<DiaryEntry> diary, String unit) {
    // The diary, and the rewatches of single parts (set in a part or with
    // «×2»): those live in the part, but belong to the history too.
    final all = <_DiaryRow>[
      for (final (i, e) in diary.indexed)
        _DiaryRow(day: e.day, what: _lineText(e), count: e.count, diary: i),
      for (final (pi, r) in t.partRanges.indexed)
        for (final (k, d) in r.part.rewatches.indexed)
          _DiaryRow(
            day: d,
            what: '${partLabel(t, r.part)} · ${timesLabel(k + 2)}',
            count: r.to - r.from + 1,
            part: pi,
          ),
    ];
    // By day; without one — at the bottom.
    final sorted = [...all]..sort((a, b) => a.day.compareTo(b.day));
    final rows = sorted.reversed.toList();
    final picked = widget.viewMode ? null : _lines;
    // Picking: all of them are to be seen.
    final shown = _allDiary || picked != null ? rows : rows.take(5).toList();
    final days = {
      for (final e in all)
        if (e.day.length == 10) e.day,
    }.length;
    return [
      Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                picked != null
                    ? 'Выбрано строк: ${picked.length}'
                    : 'Дневник · дней: $days',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ),
          ),
          if (picked != null) ...[
            TextButton(
              key: const Key('diaryPickAll'),
              onPressed: () => setState(
                () => _lines = picked.length == diary.length
                    ? {}
                    : {for (var i = 0; i < diary.length; i++) i},
              ),
              child: Text(picked.length == diary.length ? 'Ни одной' : 'Все'),
            ),
            TextButton(
              key: const Key('diaryPickDo'),
              onPressed: picked.isEmpty ? null : () => _diaryLines({...picked}),
              child: const Text('Изменить'),
            ),
            IconButton(
              key: const Key('diaryPickOff'),
              tooltip: 'Снять выбор',
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => setState(() => _lines = null),
            ),
          ] else if (!widget.viewMode && diary.length > 1)
            TextButton(
              key: const Key('diaryPick'),
              onPressed: () => setState(() => _lines = {}),
              child: const Text('Выбрать'),
            ),
        ],
      ),
      for (final (n, e) in shown.indexed)
        InkWell(
          key: Key(
            e.diary != null
                ? 'diary_${e.diary}'
                : 'diaryRewatch_${e.part}_${e.what.hashCode}',
          ),
          onTap: widget.viewMode
              ? null
              : e.diary == null
              ? (picked != null
                    ? null
                    : () => editTitlePart(context, t, e.part!))
              : picked != null
              ? () => setState(
                  () => picked.remove(e.diary!) || picked.add(e.diary!),
                )
              : () => _diaryLines({e.diary!}),
          onLongPress: widget.viewMode || e.diary == null || picked != null
              ? null
              : () => setState(() => _lines = {e.diary!}),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: picked != null ? 8 : 3),
            child: Row(
              children: [
                if (picked != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Icon(
                      e.diary == null
                          ? Icons.remove
                          : picked.contains(e.diary)
                          ? Icons.check_circle
                          : Icons.circle_outlined,
                      size: 20,
                      color: picked.contains(e.diary)
                          ? context.accent
                          : NColors.textDim,
                    ),
                  ),
                SizedBox(
                  width: 110,
                  // Several lines of one day: the day once, on the first.
                  child: Text(
                    n > 0 && shown[n - 1].day == e.day
                        ? ''
                        : e.day.isEmpty
                        ? 'когда — ?'
                        : dayLabel(e.day),
                    style: TextStyle(color: context.accent, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      if (e.part != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.replay,
                            size: 14,
                            color: NColors.textDim,
                          ),
                        ),
                      Expanded(child: Text(e.what)),
                    ],
                  ),
                ),
                Text(
                  '+${e.count}',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      if (rows.length > 5 && picked == null)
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

/// A line of the diary: a diary entry ([diary] its index) or a part's
/// rewatch ([part] the part's index).
class _DiaryRow {
  final String day;
  final String what;
  final int count;
  final int? diary;
  final int? part;
  const _DiaryRow({
    required this.day,
    required this.what,
    required this.count,
    this.diary,
    this.part,
  });
}

String _one(double v) => v == v.roundToDouble()
    ? '${v.round()}'
    : v.toStringAsFixed(1).replaceAll('.', ',');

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

  /// Keeps what is entered when the app locks with the sheet open.
  final void Function(EpisodeMark)? onLock;
  const EpisodeSheet({
    this.onLock,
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
  late bool _skip = widget.mark.skip;
  late final _emotions = List.of(widget.mark.emotions);
  late final _photos = List.of(widget.mark.photos);
  late final _people = List.of(widget.mark.people);
  late final _note = TextEditingController(text: widget.mark.note);
  late final _minutes = TextEditingController(
    text: widget.mark.minutes > 0 ? '${widget.mark.minutes}' : '',
  );
  late final _events = TextEditingController(text: widget.mark.events);
  late final _best = TextEditingController(text: widget.mark.best);
  late final _quote = TextEditingController(text: widget.mark.quote);
  late bool _more =
      widget.mark.events.isNotEmpty ||
      widget.mark.best.isNotEmpty ||
      widget.mark.quote.isNotEmpty ||
      widget.mark.photos.isNotEmpty ||
      widget.mark.people.isNotEmpty;

  late final _was = jsonEncode(_mark.toJson());
  bool get _changed => !widget.readOnly && jsonEncode(_mark.toJson()) != _was;

  late final AppState _app;
  bool _listens = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listens) return;
    _listens = true;
    _was;
    _app = context.app..beforeLock.add(_locking);
  }

  void _locking() {
    if (_changed) widget.onLock?.call(_mark);
  }

  /// Back or a tap beside the sheet with something changed.
  Future<void> _leave() async {
    if (!_changed) return Navigator.pop(context);
    final keep = await askKeep(context);
    if (keep == null || !mounted) return;
    Navigator.pop(context, keep ? (_mark, null) : null);
  }

  @override
  void dispose() {
    _app.beforeLock.remove(_locking);
    _note.dispose();
    _minutes.dispose();
    _events.dispose();
    _best.dispose();
    _quote.dispose();
    super.dispose();
  }

  EpisodeMark get _mark => EpisodeMark(
    rating: _rating,
    filler: _filler,
    // Rated means seen: then it is not skipped.
    skip: _skip && _rating == 0,
    note: _note.text.trim(),
    minutes: int.tryParse(_minutes.text.trim()) ?? 0,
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) unawaited(_leave());
      },
      child: _body(context, ro, vault, dim),
    );
  }

  Widget _body(BuildContext context, bool ro, Vault vault, TextStyle dim) {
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
              const SizedBox(height: 8),
              Center(
                child: RatingLabel(
                  key: const Key('epRating'),
                  value: _rating,
                  size: 36,
                  empty: isRead(widget.node) ? 'Оценка главы' : 'Оценка серии',
                ),
              ),
              StarBar(
                value: _rating,
                size: 30,
                keyPrefix: 'epRate_',
                onChanged: ro ? null : (v) => setState(() => _rating = v),
              ),
              const SizedBox(height: 10),
              Text('Что почувствовал', style: dim),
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
              if (!widget.watched)
                SwitchListTile(
                  key: const Key('epSkip'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Не буду смотреть'),
                  subtitle: const Text('не в счёт: не мешает «Завершено»'),
                  value: _skip,
                  onChanged: ro ? null : (v) => setState(() => _skip = v),
                ),
              _text(
                'epNote',
                _note,
                'Заметка',
                'коротко: лучший бой, тут умер…',
              ),
              if (vault.settings.linkNames)
                ListenableBuilder(
                  listenable: Listenable.merge([_note, _events, _best, _quote]),
                  builder: (context, _) {
                    final named = mentionedIn(
                      [
                        _note.text,
                        _events.text,
                        _best.text,
                        _quote.text,
                      ].join('\n'),
                      vault.workCharacters(widget.node),
                    );
                    if (named.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        key: const Key('epNamed'),
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final n in named)
                            ActionChip(
                              key: Key('epNamed_${n.displayTitle}'),
                              avatar: const Icon(Icons.person, size: 16),
                              label: Text(n.displayTitle),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => openNode(context, n),
                            ),
                        ],
                      ),
                    );
                  },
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
                  isRead(widget.node) ? 'Главное в главе' : 'Главное в серии',
                  'что произошло: признание, [[Кагуя]] проиграла…',
                  lines: 2,
                ),
                _text('epBest', _best, 'Лучший момент', 'сцена на крыше'),
                _text('epQuote', _quote, 'Цитата', '«О, как мило»'),
                if (!isRead(widget.node))
                  TextField(
                    key: const Key('epMinutes'),
                    controller: _minutes,
                    readOnly: ro,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Длительность, мин',
                      hintText: 'если не как у остальных серий',
                    ),
                  ),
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
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('epWatchTo'),
                        icon: Icon(
                          widget.watched ? Icons.remove_done : Icons.done,
                        ),
                        label: Text(
                          widget.watched
                              ? watchWords(widget.node).didNot
                              : watchWords(widget.node).did,
                        ),
                        onPressed: () =>
                            Navigator.pop(context, (_mark, !widget.watched)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        key: const Key('epSave'),
                        onPressed: () => Navigator.pop(context, (_mark, null)),
                        child: const Text('Готово'),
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

/// Ranges, filler or not, and "не буду смотреть" for them.
typedef FillerPick = ({List<(int, int)> ranges, bool filler, bool skip});

class _FillerDialogState extends State<_FillerDialog> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _list = TextEditingController();
  bool _skip = false;

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _list.dispose();
    super.dispose();
  }

  FillerPick? _pick(bool on) {
    final ranges = parseRanges(_list.text);
    final a = int.tryParse(_from.text.trim()) ?? 0;
    final b = int.tryParse(_to.text.trim()) ?? a;
    if (a > 0 && b >= a) ranges.add((a, b.clamp(a, a + 2000)));
    if (ranges.isEmpty) return null;
    return (ranges: ranges, filler: on, skip: on && _skip);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Филлеры'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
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
          const SizedBox(height: 8),
          TextField(
            key: const Key('fillerList'),
            controller: _list,
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Или списком',
              hintText: '64-109, 128-137, 147-149',
              helperText: 'Можно вставить список филлеров с сайта',
            ),
          ),
          CheckboxListTile(
            key: const Key('fillerSkip'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Не буду их смотреть'),
            value: _skip,
            onChanged: (v) => setState(() => _skip = v ?? false),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: const Key('fillerOff'),
        onPressed: () => Navigator.pop(context, _pick(false)),
        child: const Text('НЕ ФИЛЛЕРЫ'),
      ),
      TextButton(
        key: const Key('fillerOn'),
        onPressed: () => Navigator.pop(context, _pick(true)),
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
