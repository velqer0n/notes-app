import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/covers.dart';
import '../../data/episodes.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/month_pager.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/episode_grid.dart' show episodeLabel;
import '../../data/models.dart';
import 'day_screen.dart';
import '../widgets/quiet_builder.dart';

/// Month of watching: each day how many episodes and how long, across all
/// titles, from the diaries; a day below with what it was.
class WatchCalendarScreen extends StatefulWidget {
  const WatchCalendarScreen({super.key});

  @override
  State<WatchCalendarScreen> createState() => _WatchCalendarScreenState();
}

class _WatchCalendarScreenState extends State<WatchCalendarScreen> {
  late DateTime _at = DateUtils.dateOnly(episodeClock());
  String get _day => dayKey(_at);
  DateTime get _month => DateTime(_at.year, _at.month);

  void _pick(DateTime d) => setState(() => _at = d);

  static const _plainKey = 'watchCalendarPlain';

  /// «12 серий · глав 3 · 5 ч · дней 4».
  static String _sum(Map<String, WatchDay> days, String none) {
    var eps = 0, chapters = 0, minutes = 0, unknown = 0, rough = 0;
    for (final MapEntry(:key, value: d) in days.entries) {
      if (!_exact(key)) rough += d.episodes + d.chapters;
      eps += d.episodes;
      chapters += d.chapters;
      minutes += d.minutes;
      unknown += d.unknown;
    }
    return days.isEmpty
        ? none
        : [
            if (eps > 0) '$eps ${episodesWord(eps)}',
            if (chapters > 0) 'глав $chapters',
            if (minutes > 0) minutesText(minutes),
            if (unknown > 0) 'без длительности $unknown',
            if (days.keys.any(_exact)) 'дней ${days.keys.where(_exact).length}',
            if (rough > 0) 'без точного дня $rough',
          ].join(' · ');
  }

  /// Not «примерно месяц» («2025-03») or «только год» («2025»).
  static bool _exact(String day) => day.length == 10;

  static int _most(Map<String, WatchDay> days) => days.entries.fold(
    0,
    (a, e) =>
        _exact(e.key) ? math.max(a, e.value.episodes + e.value.chapters) : a,
  );

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final notes = vault.allNotes();
        final m = _month;
        // The months beside it are seen while it is turned.
        final around = watchDays(
          notes,
          // «2025-03», without a day, comes before «2025-03-01».
          dayKey(DateTime(m.year, m.month - 1)).substring(0, 7),
          dayKey(DateTime(m.year, m.month + 2)),
        );
        final prefix = dayKey(m).substring(0, 7);
        final days = {
          for (final MapEntry(:key, :value) in around.entries)
            if (key.startsWith(prefix)) key: value,
        };
        final most = _most(days);
        final plain = context.app.settings.views[_plainKey] == true;
        Map<String, WatchDay> ofYear(int y) =>
            watchDays(notes, '$y', '${y + 1}');
        final day = days[_day];
        final dim = TextStyle(color: NColors.textDim, fontSize: 13);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Календарь просмотров'),
            actions: [
              IconButton(
                key: const Key('watchCovers'),
                tooltip: plain ? 'С обложками' : 'Без обложек',
                icon: Icon(plain ? Icons.image_outlined : Icons.grid_on),
                onPressed: () => context.app.keepView(_plainKey, !plain),
              ),
            ],
          ),
          body: ListView(
            key: const Key('watchCalendar'),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  _sum(days, 'В этом месяце ничего не отмечено'),
                  key: const Key('watchMonthTotal'),
                  textAlign: TextAlign.center,
                  style: dim,
                ),
              ),
              MonthPager(
                prevKey: 'watchPrevMonth',
                nextKey: 'watchNextMonth',
                dayKeys: 'watchDay_',
                cellHeight: 66,
                month: _month,
                today: DateUtils.dateOnly(episodeClock()),
                selected: _at,
                onPick: _pick,
                marks: (y) {
                  final d = ofYear(y);
                  final top = _most(d);
                  return {
                    for (final MapEntry(:key, :value) in d.entries)
                      if (_exact(key))
                        DateTime.parse(
                          key,
                        ): (value.episodes + value.chapters) / math.max(1, top),
                  };
                },
                yearText: (y) => _sum(ofYear(y), 'Ничего не отмечено'),
                cell: (context, d) => _Cell(
                  day: d,
                  watched: around[dayKey(d)],
                  most: most,
                  covers: !plain,
                ),
              ),
              DaySwipe(
                day: _at,
                onPick: _pick,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              DateFormat('d MMMM, EEEE', 'ru').format(_at),
                              key: const Key('watchDayName'),
                              style: TextStyle(color: NColors.textDim),
                            ),
                          ),
                          TextButton(
                            key: const Key('watchOpenDay'),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DayScreen(day: _day),
                              ),
                            ),
                            child: const Text('Править день'),
                          ),
                        ],
                      ),
                    ),
                    if (day == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Text(
                          'В этот день ничего не отмечено',
                          style: dim,
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          [
                            if (day.episodes > 0)
                              '${day.episodes} ${episodesWord(day.episodes)}',
                            if (day.chapters > 0) 'глав ${day.chapters}',
                            if (day.minutes > 0) minutesText(day.minutes),
                            if (day.unknown > 0)
                              'без длительности ${day.unknown}',
                          ].join(' · '),
                          key: const Key('watchDayTotal'),
                        ),
                      ),
                      for (final (t, e) in day.lines)
                        ListTile(
                          key: Key('watchLine_${t.id}_${e.from}'),
                          leading: CoverIcon(node: t, vault: vault, size: 40),
                          title: Text(t.displayTitle),
                          subtitle: Text(_range(t, e)),
                          onTap: () => openNode(context, t),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _range(Node t, DiaryEntry e) {
    final what = e.from == e.to
        ? episodeLabel(t, e.from)
        : '${episodeLabel(t, e.from)} – ${episodeLabel(t, e.to)}';
    if (isRead(t)) return what;
    var m = 0, unknown = 0;
    for (var i = e.from; i <= e.to; i++) {
      final x = episodeMinutes(t, i);
      x == null ? unknown++ : m += x;
    }
    return [
      what,
      if (m > 0) minutesText(m),
      if (unknown == e.count) 'длительность неизвестна',
    ].join(' · ');
  }
}

/// «серия», «серии», «серий».
String episodesWord(int n) {
  final d = n % 10, h = n % 100;
  if (d == 1 && h != 11) return 'серия';
  if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'серии';
  return 'серий';
}

/// A day: how much there was, over the cover of what was watched most.
class _Cell extends StatelessWidget {
  final DateTime day;
  final WatchDay? watched;
  final int most;
  final bool covers;
  const _Cell({
    required this.day,
    required this.watched,
    required this.most,
    required this.covers,
  });

  @override
  Widget build(BuildContext context) {
    final d = watched;
    final n = (d?.episodes ?? 0) + (d?.chapters ?? 0);
    if (d == null || n == 0) {
      return Center(
        child: Text('${day.day}', style: TextStyle(color: NColors.textDim)),
      );
    }
    final vault = context.vault;
    Cover? cover;
    if (covers) {
      final by = <Node, int>{};
      for (final (t, e) in d.lines) {
        by[t] = (by[t] ?? 0) + e.count;
      }
      final titles = by.keys.toList()..sort((a, b) => by[b]!.compareTo(by[a]!));
      cover = titles
          .map((t) => coverOf(vault, t))
          .nonNulls
          .where((c) => c.att?.kind != AttachmentKind.video)
          .firstOrNull;
    }
    // Darker for a bigger day, as a heat map.
    final heat = most == 0 ? 0.3 : 0.18 + 0.5 * (n / most).clamp(0, 1);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: context.accent.withValues(alpha: heat)),
        if (cover != null) ...[
          EncryptedImage(attachmentId: cover.id, cacheWidth: 160),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black38, Colors.black12, Colors.black87],
              ),
            ),
          ),
        ],
        Positioned(
          left: 5,
          top: 3,
          child: Text(
            '${day.day}',
            style: TextStyle(
              fontSize: 11,
              color: cover == null ? NColors.textDim : Colors.white,
            ),
          ),
        ),
        Positioned(
          left: 2,
          right: 2,
          bottom: 3,
          child: Column(
            children: [
              Text(
                '$n',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                  color: cover == null ? null : Colors.white,
                ),
              ),
              if (d.minutes > 0)
                Text(
                  _short(d.minutes),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    color: cover == null ? null : Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// «2ч», «1ч20», «45м» — fits a day cell.
  static String _short(int m) {
    if (m < 60) return '$mм';
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$hч' : '$hч${r.toString().padLeft(2, '0')}';
  }
}
