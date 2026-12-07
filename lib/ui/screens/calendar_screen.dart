import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/vault.dart' show CalendarEvent, CalendarEventKind;
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

const _birthdayColor = Color(0xFFF48FB1);
const _deadlineColor = Color(0xFFFFB74D);
const _reminderColor = Color(0xFF80CBC4);

/// Month view of reminders and birthdays, with the chosen day's list.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late DateTime _day = DateUtils.dateOnly(DateTime.now());

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final from = DateTime(_month.year, _month.month);
        final to = DateTime(_month.year, _month.month + 1);
        final events = vault.events(from, to);
        final byDay = <DateTime, List<CalendarEvent>>{};
        for (final e in events) {
          byDay.putIfAbsent(DateUtils.dateOnly(e.at), () => []).add(e);
        }
        final dayEvents = vault.events(_day, _day.add(const Duration(days: 1)));
        final now = DateTime.now();
        final soon = vault
            .events(now, now.add(const Duration(days: 30)))
            .where(
              (e) =>
                  !e.at.isBefore(now) || e.kind != CalendarEventKind.reminder,
            )
            .take(20)
            .toList();
        return Scaffold(
          appBar: AppBar(title: const Text('Календарь')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Row(
                children: [
                  IconButton(
                    key: const Key('prevMonth'),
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
                    key: const Key('nextMonth'),
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => setState(
                      () => _month = DateTime(_month.year, _month.month + 1),
                    ),
                  ),
                ],
              ),
              _MonthGrid(
                month: _month,
                selected: _day,
                byDay: byDay,
                onPick: (d) => setState(() => _day = d),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  DateFormat('d MMMM, EEEE', 'ru').format(_day),
                  style: const TextStyle(color: NColors.textDim),
                ),
              ),
              if (dayEvents.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text(
                    'Ничего. Напоминание ставится в меню ⋮ любой заметки.',
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
              for (final e in dayEvents) _EventTile(e),
              if (soon.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 20, 16, 4),
                  child: Text(
                    'Ближайшие 30 дней',
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                for (final e in soon) _EventTile(e, showDate: true),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final DateTime selected;
  final Map<DateTime, List<CalendarEvent>> byDay;
  final ValueChanged<DateTime> onPick;
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.byDay,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday - 1; // Monday first
    final days = DateTime(month.year, month.month + 1, 0).day;
    final today = DateUtils.dateOnly(DateTime.now());
    const names = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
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
                    style: const TextStyle(
                      fontSize: 12,
                      color: NColors.textDim,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var week = 0; week * 7 < lead + days; week++)
            Row(
              children: [
                for (var wd = 0; wd < 7; wd++)
                  Expanded(
                    child: Builder(
                      builder: (c) {
                        final dayNo = week * 7 + wd - lead + 1;
                        if (dayNo < 1 || dayNo > days) {
                          return const SizedBox(height: 46);
                        }
                        final d = DateTime(month.year, month.month, dayNo);
                        final ev = byDay[d] ?? const [];
                        final isSel = d == selected;
                        return InkWell(
                          key: Key('day_$dayNo'),
                          onTap: () => onPick(d),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            height: 46,
                            margin: const EdgeInsets.all(1),
                            decoration: BoxDecoration(
                              color: isSel ? NColors.panelLight : null,
                              borderRadius: BorderRadius.circular(6),
                              border: d == today
                                  ? Border.all(color: context.accent)
                                  : null,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text('$dayNo'),
                                const SizedBox(height: 3),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (ev.any(
                                      (e) =>
                                          e.kind == CalendarEventKind.reminder,
                                    ))
                                      _dot(_reminderColor),
                                    if (ev.any(
                                      (e) =>
                                          e.kind == CalendarEventKind.birthday,
                                    ))
                                      _dot(_birthdayColor),
                                    if (ev.any(
                                      (e) =>
                                          e.kind == CalendarEventKind.deadline,
                                    ))
                                      _dot(_deadlineColor),
                                  ],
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

  Widget _dot(Color c) => Container(
    width: 6,
    height: 6,
    margin: const EdgeInsets.symmetric(horizontal: 1),
    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
  );
}

class _EventTile extends StatelessWidget {
  final CalendarEvent e;
  final bool showDate;
  const _EventTile(this.e, {this.showDate = false});

  @override
  Widget build(BuildContext context) {
    final birthday = e.kind == CalendarEventKind.birthday;
    if (e.kind == CalendarEventKind.deadline) {
      return ListTile(
        dense: true,
        leading: SizedBox(width: 34, child: ItemIcon(node: e.node, size: 30)),
        title: Text(e.node.displayTitle),
        subtitle: Text(
          [
            if (showDate) DateFormat('d MMMM', 'ru').format(e.at),
            e.label,
          ].join(' · '),
        ),
        trailing: const Icon(Icons.event_busy, color: _deadlineColor),
        onTap: () => openNode(context, e.node),
      );
    }
    final r = e.node.reminder;
    final when = birthday
        ? (showDate ? DateFormat('d MMMM', 'ru').format(e.at) : '')
        : DateFormat(showDate ? 'd MMM, HH:mm' : 'HH:mm', 'ru').format(e.at);
    return ListTile(
      dense: true,
      leading: SizedBox(width: 34, child: ItemIcon(node: e.node, size: 30)),
      title: Text(
        birthday
            ? 'День рождения: ${e.node.displayTitle}'
            : e.node.displayTitle,
      ),
      subtitle: Text(
        [
          when,
          if (!birthday && r != null && r.text.isNotEmpty) r.text,
        ].where((s) => s.isNotEmpty).join(' · '),
      ),
      trailing: Icon(
        birthday ? Icons.cake : Icons.alarm,
        color: birthday ? _birthdayColor : _reminderColor,
      ),
      onTap: () => openNode(context, e.node),
    );
  }
}
