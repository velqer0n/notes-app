import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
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
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late String _day = dayKey(episodeClock());

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final from = dayKey(_month);
        final to = dayKey(DateTime(_month.year, _month.month + 1));
        final days = watchDays(vault.allNotes(), from, to);
        var eps = 0, chapters = 0, minutes = 0, unknown = 0;
        for (final d in days.values) {
          eps += d.episodes;
          chapters += d.chapters;
          minutes += d.minutes;
          unknown += d.unknown;
        }
        final most = days.values.fold(
          0,
          (a, d) => d.episodes > a ? d.episodes : a,
        );
        final day = days[_day];
        final dim = TextStyle(color: NColors.textDim, fontSize: 13);
        return Scaffold(
          appBar: AppBar(title: const Text('Календарь просмотров')),
          body: ListView(
            key: const Key('watchCalendar'),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Row(
                children: [
                  IconButton(
                    key: const Key('watchPrevMonth'),
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => setState(
                      () => _month = DateTime(_month.year, _month.month - 1),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      toBeginningOfSentenceCase(
                        DateFormat('LLLL yyyy', 'ru').format(_month),
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                  IconButton(
                    key: const Key('watchNextMonth'),
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => setState(
                      () => _month = DateTime(_month.year, _month.month + 1),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  key: const Key('watchMonthTotal'),
                  days.isEmpty
                      ? 'В этом месяце ничего не отмечено'
                      : [
                          if (eps > 0) '$eps ${episodesWord(eps)}',
                          if (chapters > 0) 'глав $chapters',
                          if (minutes > 0) minutesText(minutes),
                          if (unknown > 0) 'без длительности $unknown',
                          'дней ${days.length}',
                        ].join(' · '),
                  textAlign: TextAlign.center,
                  style: dim,
                ),
              ),
              _Grid(
                month: _month,
                days: days,
                most: most,
                selected: _day,
                onPick: (d) => setState(() => _day = d),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        DateFormat(
                          'd MMMM, EEEE',
                          'ru',
                        ).format(DateTime.parse(_day)),
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    TextButton(
                      key: const Key('watchOpenDay'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => DayScreen(day: _day)),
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
                  child: Text('В этот день ничего не отмечено', style: dim),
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
                      if (day.unknown > 0) 'без длительности ${day.unknown}',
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

class _Grid extends StatelessWidget {
  final DateTime month;
  final Map<String, WatchDay> days;
  final int most;
  final String selected;
  final ValueChanged<String> onPick;
  const _Grid({
    required this.month,
    required this.days,
    required this.most,
    required this.selected,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday - 1; // Monday first
    final count = DateTime(month.year, month.month + 1, 0).day;
    final today = dayKey(episodeClock());
    const names = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
    final accent = context.accent;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              for (final n in names)
                Expanded(
                  child: Text(
                    n,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: NColors.textDim),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var week = 0; week * 7 < lead + count; week++)
            Row(
              children: [
                for (var wd = 0; wd < 7; wd++)
                  Expanded(
                    child: Builder(
                      builder: (c) {
                        final no = week * 7 + wd - lead + 1;
                        if (no < 1 || no > count) {
                          return const SizedBox(height: 58);
                        }
                        final key = dayKey(
                          DateTime(month.year, month.month, no),
                        );
                        final d = days[key];
                        final n = (d?.episodes ?? 0) + (d?.chapters ?? 0);
                        // Darker for a bigger day, as a heat map.
                        final heat = n == 0 || most == 0
                            ? 0.0
                            : 0.18 + 0.5 * (d!.episodes / most).clamp(0, 1);
                        return InkWell(
                          key: Key('watchDay_$no'),
                          onTap: () => onPick(key),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            height: 58,
                            margin: const EdgeInsets.all(1),
                            decoration: BoxDecoration(
                              color: n > 0
                                  ? accent.withValues(alpha: heat)
                                  : null,
                              borderRadius: BorderRadius.circular(6),
                              border: key == selected
                                  ? Border.all(color: Colors.white70, width: 2)
                                  : key == today
                                  ? Border.all(color: accent)
                                  : null,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '$no',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: NColors.textDim,
                                  ),
                                ),
                                if (n > 0)
                                  Text(
                                    '$n',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                if ((d?.minutes ?? 0) > 0)
                                  Text(
                                    _short(d!.minutes),
                                    style: const TextStyle(fontSize: 10),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// «2ч», «1ч20», «45м» — fits a day cell.
  static String _short(int m) {
    if (m < 60) return '$mм';
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$hч' : '$hч${r.toString().padLeft(2, '0')}';
  }
}
