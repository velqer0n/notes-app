import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/title_parts.dart';
import '../../data/vault.dart' show jsonClone;
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/toasts.dart';
import '../widgets/watch_day.dart';
import 'watch_calendar_screen.dart';

/// «Сегодня посмотрел»: everything marked on one day, across all titles,
/// to check it and put right a wrong day or a wrong mark. Arrows go to
/// the days before.
class DayScreen extends StatefulWidget {
  final String? day;
  const DayScreen({super.key, this.day});

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _DayScreenState extends State<DayScreen> {
  late String _day = widget.day ?? dayKey(episodeClock());

  String get _today => dayKey(episodeClock());

  void _shift(int days) {
    final d = DateTime.parse(_day).add(Duration(days: days));
    setState(() => _day = dayKey(d));
  }

  String _title() {
    if (_day == _today) return 'Сегодня посмотрел';
    final y = dayKey(episodeClock().subtract(const Duration(days: 1)));
    if (_day == y) return 'Вчера посмотрел';
    return DateFormat('d MMMM, EEEE', 'ru').format(DateTime.parse(_day));
  }

  Future<void> _pickDay() async {
    final now = episodeClock();
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_day),
      firstDate: DateTime(1990),
      lastDate: now,
    );
    if (d != null) setState(() => _day = dayKey(d));
  }

  Future<void> _moveDay(Node t, DiaryEntry e) async {
    final d = await askWatchDay(
      context,
      title: watchWords(t).when,
      subtitle: '${t.displayTitle}: ${_eps(t, e)}',
    );
    if (d == null || !mounted) return;
    setWatchDay(t, e.from, e.to, d);
    await context.vault.save(t);
  }

  Future<void> _unwatch(Node t, DiaryEntry e) async {
    final vault = context.vault;
    final saved = jsonClone(t.data);
    unmarkWatched(t, e.from, e.to);
    t.data['ratedSeen'] = true;
    await vault.save(t);
    Toasts.instance.show(
      '${t.displayTitle}: ${_eps(t, e)} — не ${watchWords(t).done}',
      action: ToastAction('ОТМЕНИТЬ', () async {
        t.data = jsonClone(saved);
        await vault.save(t);
      }),
    );
  }

  String _eps(Node t, DiaryEntry e) =>
      episodesText(t, [for (var i = e.from; i <= e.to; i++) i]);

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final list = watchedOn(vault.allNotes(), _day);
        final eps = list.fold(0, (a, x) => a + x.$2.count);
        final titles = {for (final x in list) x.$1.id}.length;
        return Scaffold(
          appBar: AppBar(
            title: Text(_title(), key: const Key('dayTitle')),
            actions: [
              IconButton(
                key: const Key('dayCalendar'),
                tooltip: 'Календарь просмотров',
                icon: const Icon(Icons.calendar_month),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const WatchCalendarScreen(),
                  ),
                ),
              ),
              IconButton(
                key: const Key('dayPrev'),
                tooltip: 'День раньше',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _shift(-1),
              ),
              IconButton(
                key: const Key('dayNext'),
                tooltip: 'День позже',
                icon: const Icon(Icons.chevron_right),
                onPressed: _day == _today ? null : () => _shift(1),
              ),
              IconButton(
                tooltip: 'Выбрать день',
                icon: const Icon(Icons.calendar_month),
                onPressed: _pickDay,
              ),
            ],
          ),
          body: list.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'В этот день ничего не отмечено',
                      key: const Key('dayEmpty'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                )
              : ListView(
                  key: const Key('dayList'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                      child: Text(
                        '$eps ${_plural(eps)} · ${titles == 1 ? '1 тайтл' : '$titles тайтла'}',
                        key: const Key('dayTotal'),
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    for (final (t, e) in list)
                      Card(
                        key: Key('dayEntry_${t.id}_${e.from}'),
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: SizedBox(
                            width: 36,
                            child: ItemIcon(node: t),
                          ),
                          title: Text(
                            t.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              _eps(t, e),
                              if (e.view > 1) '${e.view}-й раз',
                            ].join(' · '),
                          ),
                          onTap: () => openNode(context, t),
                          trailing: e.view != t.viewNo
                              ? null
                              : PopupMenuButton<String>(
                                  key: Key('dayMenu_${t.id}_${e.from}'),
                                  onSelected: (v) => v == 'day'
                                      ? _moveDay(t, e)
                                      : _unwatch(t, e),
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(
                                      key: Key('dayMove'),
                                      value: 'day',
                                      child: Text('Другой день'),
                                    ),
                                    PopupMenuItem(
                                      key: const Key('dayUnwatch'),
                                      value: 'unwatch',
                                      child: Text(watchWords(t).didNot),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }

  static String _plural(int n) {
    final m10 = n % 10, m100 = n % 100;
    if (m10 == 1 && m100 != 11) return 'серия';
    if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return 'серии';
    return 'серий';
  }
}
