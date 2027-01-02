import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart' show episodeClock, Episodes;
import '../../data/period_stats.dart';
import '../../data/stats.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/title_header.dart' show statusLabel;
import '../../data/year_summary.dart' show summaryGroups, summaryGroupOf;
import 'day_screen.dart';
import 'picked_screen.dart';
import 'makers_screen.dart';
import 'year_screen.dart';
import '../widgets/quiet_builder.dart';

/// "Статистика": what was watched and read in a week, a month, a year or
/// all the time, records; then the library: types, ratings, genres.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key});

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  Period _period = Period.month;

  /// Only anime, films, books… (null = everything).
  String? _group;
  DateTime _at = episodeClock();

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Статистика')),
      // Rebuilt when a note opened from here is edited.
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) => _body(context, computeStats(vault)),
      ),
    );
  }

  String _periodLabel(PeriodStats p) {
    final ru = 'ru';
    switch (_period) {
      case Period.week:
        final a = DateTime.parse(p.from);
        final b = DateTime.parse(p.to).subtract(const Duration(days: 1));
        return a.month == b.month
            ? '${a.day}–${DateFormat('d MMMM', ru).format(b)}'
            : '${DateFormat('d MMM', ru).format(a)} – '
                  '${DateFormat('d MMM', ru).format(b)}';
      case Period.month:
        final m = DateFormat('LLLL yyyy', ru).format(_at);
        return m[0].toUpperCase() + m.substring(1);
      case Period.year:
        return '${_at.year}';
      case Period.all:
        return 'Всё время';
    }
  }

  bool get _atNow {
    final (from, _) = periodBounds(_period, episodeClock());
    final (mine, _) = periodBounds(_period, _at);
    return from == mine;
  }

  List<Widget> _watching(BuildContext context) {
    final vault = context.vault;
    final everything = vault.allNotes();
    final groups = [
      for (final g in [...summaryGroups.keys, 'Другое'])
        if (everything.any(
          (n) =>
              n.data['template'] == 'title' &&
              n.diary.isNotEmpty &&
              summaryGroupOf(n) == g,
        ))
          g,
    ];
    final group = groups.contains(_group) ? _group : null;
    final all = group == null
        ? everything
        : [
            for (final n in everything)
              if (n.data['template'] != 'title' || summaryGroupOf(n) == group)
                n,
          ];
    final p = periodStats(all, _period, _at);
    final r = records(all);
    if (r.dayCount == 0 && p.total == 0) return const [];
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    String day(String d) => d.isEmpty
        ? ''
        : DateFormat('d MMM yyyy', 'ru').format(DateTime.parse(d));
    return [
      Wrap(
        spacing: 6,
        children: [
          for (final (v, key, label) in const [
            (Period.week, 'statsWeek', 'Неделя'),
            (Period.month, 'statsMonth', 'Месяц'),
            (Period.year, 'statsYear', 'Год'),
            (Period.all, 'statsAll', 'Всё время'),
          ])
            ChoiceChip(
              key: Key(key),
              label: Text(label),
              selected: _period == v,
              onSelected: (_) => setState(() {
                _period = v;
                _at = episodeClock();
              }),
            ),
        ],
      ),
      if (groups.length > 1)
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              key: const Key('statsGroup_all'),
              label: const Text('Всё'),
              selected: group == null,
              onSelected: (_) => setState(() => _group = null),
            ),
            for (final g in groups)
              ChoiceChip(
                key: Key('statsGroup_$g'),
                label: Text(g),
                selected: group == g,
                onSelected: (_) => setState(() => _group = g),
              ),
          ],
        ),
      Row(
        children: [
          if (_period != Period.all)
            IconButton(
              key: const Key('statsPrev'),
              icon: const Icon(Icons.chevron_left),
              onPressed: () =>
                  setState(() => _at = shiftPeriod(_period, _at, -1)),
            ),
          Expanded(
            child: Text(
              _periodLabel(p),
              key: const Key('statsPeriod'),
              textAlign: _period == Period.all
                  ? TextAlign.start
                  : TextAlign.center,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          if (_period != Period.all)
            IconButton(
              key: const Key('statsNext'),
              icon: const Icon(Icons.chevron_right),
              onPressed: _atNow
                  ? null
                  : () => setState(() => _at = shiftPeriod(_period, _at, 1)),
            ),
        ],
      ),
      _Tiles(
        children: [
          _Tile('Серий', p.watched, key: const Key('statsEpisodes')),
          if (p.read > 0)
            _Tile('Глав', p.read, key: const Key('statsChapters')),
          _Tile('Часов', p.hours),
          _Tile('Дней', p.days.length, key: const Key('statsDays')),
          _Tile(
            'Тайтлов',
            p.titles.length,
            key: const Key('statsTitles'),
            onTap: () => openPicked(
              context,
              '${_periodLabel(p)}${group == null ? '' : ' · ${group.toLowerCase()}'}',
              [for (final (n, _) in p.titles) n.id],
            ),
          ),
        ],
      ),
      if (p.bestDayCount > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Больше всего за день: ${p.bestDayCount} — ${day(p.bestDay)}',
            key: const Key('statsBestDay'),
            style: dim,
          ),
        ),
      if (p.buckets.values.any((v) => v > 0))
        _Columns(
          period: _period,
          buckets: p.buckets,
          onTap: _period == Period.week || _period == Period.month
              ? (d) => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => DayScreen(day: d)),
                )
              : _period == Period.year
              ? (m) => setState(() {
                  _period = Period.month;
                  _at = DateTime.parse('$m-01');
                })
              : (y) => setState(() {
                  _period = Period.year;
                  _at = DateTime(int.parse(y));
                }),
        ),
      if (p.titles.isNotEmpty) ...[
        const _Header('Больше всего'),
        for (final (n, c) in p.titles.take(5))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(
              n.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text('$c', style: const TextStyle(fontSize: 15)),
            onTap: () => openNode(context, n),
          ),
      ],
      if (r.dayCount > 0) ...[
        const _Header('Рекорды'),
        Container(
          key: const Key('statsRecords'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: NColors.panel,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Record('За день', '${r.dayCount}', day(r.day)),
              if (r.monthCount > 0)
                _Record(
                  'За месяц',
                  '${r.monthCount}',
                  DateFormat(
                    'LLLL yyyy',
                    'ru',
                  ).format(DateTime.parse('${r.month}-01')),
                ),
              if (r.yearCount > 0)
                _Record('За год', '${r.yearCount}', '${r.year}'),
              if (r.streak > 1)
                _Record('Дней подряд', '${r.streak}', 'до ${day(r.streakEnd)}'),
              if (r.binge case (final n, final d, final c))
                _Record('Запоем', '$c', '${n.displayTitle} · ${day(d)}'),
            ],
          ),
        ),
      ],
      const _Header('Библиотека'),
    ];
  }

  Widget _body(BuildContext context, Stats s) => ListView(
    key: const Key('statsList'),
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 32),
    children: [
      ..._watching(context),
      if (s.titles > 0)
        Card(
          color: NColors.panel,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            key: const Key('yearSummary'),
            leading: const Icon(Icons.auto_awesome),
            title: const Text('Итоги года'),
            subtitle: const Text('Сколько серий, лучшее, по месяцам'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const YearScreen()),
            ),
          ),
        ),
      if (s.titles > 0)
        Card(
          color: NColors.panel,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            key: const Key('makersOpen'),
            leading: const Icon(Icons.groups_outlined),
            title: const Text('Студии и авторы'),
            subtitle: const Text('Средний балл по оценкам их работ'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MakersScreen()),
            ),
          ),
        ),
      // Headline numbers are tiles, not charts.
      _Tiles(
        children: [
          _Tile('Тайтлов', s.titles),
          _Tile('Персонажей', s.characters),
          _Tile('Организаций', s.groups),
          _Tile('Связей', s.relations),
          _Tile('Серий / глав', s.episodes),
          _Tile('Часов в играх', s.gameHours),
          _Tile('Рецептов', s.recipes),
          _Tile('Топов', s.tops),
          _Tile('Учёток', s.accounts),
          _Tile('Людей', s.people),
          _Tile('Всего записей', s.notes),
        ],
      ),
      if (s.byKind.isNotEmpty)
        _Bars(title: 'Тайтлы по типам', rows: _sorted(s.byKind)),
      if (s.byStatus.isNotEmpty)
        _Bars(
          title: 'По статусу',
          rows: _sorted({
            for (final e in s.byStatus.entries) statusLabel(e.key, ''): e.value,
          }),
        ),
      if (s.genres.isNotEmpty)
        _Bars(
          title: 'Любимые жанры',
          rows: [
            for (final e in s.genres.take(10))
              (e.key, e.value.toDouble(), '${e.value}'),
          ],
        ),
      if (s.avgRating.isNotEmpty)
        _Bars(
          title: 'Средняя оценка',
          max: 10,
          rows: [
            for (final e
                in (s.avgRating.entries.toList()
                  ..sort((a, b) => b.value.compareTo(a.value))))
              (e.key, e.value, e.value.toStringAsFixed(1)),
          ],
        ),
      if (s.ratingSpread.isNotEmpty)
        _Bars(
          title: 'Сколько каких оценок',
          rows: [
            for (var r = 11; r >= 1; r--)
              if (s.ratingSpread[r] != null)
                ('★ $r', s.ratingSpread[r]!.toDouble(), '${s.ratingSpread[r]}'),
          ],
        ),
      if (s.best.isNotEmpty) ...[
        const _Header('Лучшее по оценке'),
        for (final n in s.best)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(n.displayTitle),
            subtitle: Text(ratingGroup(n)),
            trailing: Text(
              '★ ${n.shownRating}',
              style: const TextStyle(color: NColors.yellow, fontSize: 16),
            ),
            onTap: () => openNode(context, n),
          ),
      ],
      if (s.titles == 0)
        Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Добавьте аниме, фильмы, книги или игры через ＋ — '
            'здесь появятся жанры, оценки и прогресс.',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
        ),
    ],
  );

  static List<(String, double, String)> _sorted(Map<String, int> m) {
    final l = m.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in l) (e.key, e.value.toDouble(), '${e.value}')];
  }
}

/// The tiles in rows as wide as the screen.
class _Tiles extends StatelessWidget {
  final List<_Tile> children;
  const _Tiles({required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Grows with the font so a long word is never broken mid-word.
      final least = MediaQuery.textScalerOf(context).scale(108);
      final n = math.max(1, (box.maxWidth + 8) ~/ (least + 8));
      final width = (box.maxWidth - 8 * (n - 1)) / n - .01;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final t in children) SizedBox(width: width, child: t)],
      );
    },
  );
}

class _Tile extends StatelessWidget {
  final String label;
  final int value;
  final VoidCallback? onTap;
  const _Tile(this.label, this.value, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final tap = value > 0 ? onTap : null;
    return Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$value',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (tap != null)
                    Icon(Icons.chevron_right, size: 18, color: NColors.textDim),
                ],
              ),
              Text(
                label,
                style: TextStyle(fontSize: 12, color: NColors.textDim),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Record extends StatelessWidget {
  final String label;
  final String value;
  final String when;
  const _Record(this.label, this.value, this.when);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(110),
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: NColors.textDim),
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            when,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: NColors.textDim, fontSize: 12.5),
          ),
        ),
      ],
    ),
  );
}

/// Columns of a period: days of a week or month, months of a year, years.
/// A tap opens that day (or the month, the year).
class _Columns extends StatelessWidget {
  final Period period;
  final Map<String, int> buckets;
  final void Function(String key) onTap;
  const _Columns({
    required this.period,
    required this.buckets,
    required this.onTap,
  });

  static const _wd = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
  static const _months = [
    'Я', 'Ф', 'М', 'А', 'М', 'И', 'И', 'А', 'С', 'О', 'Н', 'Д', //
  ];

  String _label(String k, int i) => switch (period) {
    Period.week => _wd[i % 7],
    Period.month =>
      (i == 0 || (i + 1) % 5 == 0) ? '${int.parse(k.substring(8))}' : '',
    Period.year => _months[int.parse(k.substring(5)) - 1],
    Period.all => "'${k.substring(2)}",
  };

  @override
  Widget build(BuildContext context) {
    final keys = buckets.keys.toList();
    final top = buckets.values.fold(0, (a, b) => a > b ? a : b);
    final accent = context.accent;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: SizedBox(
        key: const Key('statsColumns'),
        height: 120,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, k) in keys.indexed)
              Expanded(
                child: GestureDetector(
                  key: Key('statsCol_$k'),
                  behavior: HitTestBehavior.opaque,
                  onTap: buckets[k]! > 0 ? () => onTap(k) : null,
                  child: Tooltip(
                    message: '${buckets[k]}',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (buckets[k]! > 0 && keys.length <= 12)
                          Text(
                            '${buckets[k]}',
                            style: TextStyle(fontSize: 10, color: NColors.text),
                          ),
                        Container(
                          height: top == 0
                              ? 0
                              : (84 * buckets[k]! / top).clamp(
                                  buckets[k]! > 0 ? 3.0 : 0.0,
                                  84.0,
                                ),
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3),
                            ),
                          ),
                        ),
                        Container(height: 1, color: NColors.textDim),
                        SizedBox(
                          height: 16,
                          child: Text(
                            _label(k, i),
                            maxLines: 1,
                            overflow: TextOverflow.visible,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 10,
                              color: NColors.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
    child: Text(text, style: const TextStyle(fontSize: 16)),
  );
}

/// One series of horizontal bars: label, thin bar, value in text colour.
class _Bars extends StatelessWidget {
  final String title;
  final List<(String, double, String)> rows;
  final double? max;
  const _Bars({required this.title, required this.rows, this.max});

  @override
  Widget build(BuildContext context) {
    final top =
        max ?? rows.map((r) => r.$2).fold<double>(0, (a, b) => a > b ? a : b);
    final accent = context.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title),
        for (final (label, v, text) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(110),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (c, box) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 12,
                        width: top <= 0
                            ? 0
                            : (box.maxWidth * (v / top)).clamp(
                                2.0,
                                box.maxWidth,
                              ),
                        decoration: BoxDecoration(
                          color: accent,
                          // Rounded at the data end, square at the baseline.
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(40),
                  child: Text(
                    text,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: NColors.text),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
