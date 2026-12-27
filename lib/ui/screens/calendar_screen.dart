import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/vault.dart' show CalendarEvent, CalendarEventKind;
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../widgets/attachments_view.dart' show NotePickerDialog;
import '../widgets/item_icon.dart';
import '../widgets/month_pager.dart';
import '../widgets/reminder_dialog.dart';
import '../widgets/quiet_builder.dart';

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
  late DateTime _day = DateUtils.dateOnly(DateTime.now());

  void _pick(DateTime d) => setState(() => _day = d);

  static const _kinds = [
    (CalendarEventKind.reminder, 'Напоминания', _reminderColor),
    (CalendarEventKind.birthday, 'Дни рождения', _birthdayColor),
    (CalendarEventKind.deadline, 'Сроки', _deadlineColor),
  ];

  static const _offKey = 'calendarOff';
  Set<String> get _off => {
    ...?(context.app.settings.views[_offKey] as List?)?.whereType<String>(),
  };

  /// A reminder for the chosen day: of a note there is, or a new one.
  Future<void> _add() async {
    final vault = context.vault, services = context.services;
    final n = await showDialog<Node>(
      context: context,
      builder: (_) => NotePickerDialog(
        vault: vault,
        exclude: '',
        hint: 'О чём напомнить: новое название или заметка',
        allowCreate: true,
        filter: (n) => !n.isFolder,
      ),
    );
    if (n == null || !mounted) return;
    final r = await editReminder(context, n, day: _day);
    if (r == null || !mounted) return;
    n.reminder = r.reminder;
    await vault.save(n);
    if (r.reminder == null) return;
    if (mounted) _pick(DateUtils.dateOnly(r.reminder!.at));
    if (!await services.requestNotificationPermission() && mounted) {
      showSnack(
        context,
        'Уведомления запрещены: разрешите их для Notty в настройках телефона',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final off = _off;
        List<CalendarEvent> events(DateTime from, DateTime to) => [
          for (final e in vault.events(from, to))
            if (!off.contains(e.kind.name)) e,
        ];
        final month = DateTime(_day.year, _day.month);
        // The months beside it are seen while it is turned.
        final byDay = <DateTime, List<CalendarEvent>>{};
        for (final e in events(
          DateTime(month.year, month.month - 1),
          DateTime(month.year, month.month + 2),
        )) {
          byDay.putIfAbsent(DateUtils.dateOnly(e.at), () => []).add(e);
        }
        final now = DateTime.now();
        final today = DateUtils.dateOnly(now);
        final dayEvents = byDay[_day] ?? const [];
        final soon = events(now, now.add(const Duration(days: 30)))
            .where(
              (e) =>
                  !e.at.isBefore(now) || e.kind != CalendarEventKind.reminder,
            )
            .take(20)
            .toList();
        return Scaffold(
          appBar: AppBar(title: const Text('Календарь')),
          floatingActionButton: FloatingActionButton(
            key: const Key('calendarAdd'),
            tooltip: 'Напоминание на этот день',
            onPressed: _add,
            child: const Icon(Icons.add_alarm),
          ),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: [
              MonthPager(
                month: month,
                today: today,
                selected: _day,
                onPick: _pick,
                marks: (year) => {
                  for (final e in events(DateTime(year), DateTime(year + 1)))
                    DateUtils.dateOnly(e.at): 1,
                },
                cell: (context, d) => _Cell(d, byDay[d] ?? const []),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    for (final (k, label, color) in _kinds)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: Key('calendarKind_${k.name}'),
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          labelPadding: const EdgeInsets.only(right: 6),
                          avatar: Icon(
                            off.contains(k.name)
                                ? Icons.circle_outlined
                                : Icons.circle,
                            size: 12,
                            color: color,
                          ),
                          label: Text(label),
                          selected: !off.contains(k.name),
                          onSelected: (on) => context.app.keepView(_offKey, [
                            for (final x in {...off, k.name})
                              if (!on || x != k.name) x,
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
              DaySwipe(
                day: _day,
                onPick: _pick,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        DateFormat('d MMMM, EEEE', 'ru').format(_day),
                        key: const Key('calendarDay'),
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ),
                    if (dayEvents.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                        child: Text(
                          'На этот день ничего нет',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    for (final e in dayEvents) _EventTile(e),
                  ],
                ),
              ),
              if (soon.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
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

class _Cell extends StatelessWidget {
  final DateTime day;
  final List<CalendarEvent> events;
  const _Cell(this.day, this.events);

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text('${day.day}'),
      const SizedBox(height: 3),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (k, _, color) in _CalendarScreenState._kinds)
            if (events.any((e) => e.kind == k))
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
        ],
      ),
    ],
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
