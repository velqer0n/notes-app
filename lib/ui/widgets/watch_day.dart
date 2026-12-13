import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';

/// "Когда смотрел?" for marking many episodes at once. Returns the day
/// (yyyy-MM-dd), '' for "long ago, don't remember" (nothing goes into the
/// diary), or null when cancelled.
Future<String?> askWatchDay(
  BuildContext context, {
  String title = 'Когда смотрел?',
  String? subtitle,
}) async {
  final now = episodeClock();
  final r = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: subtitle == null ? null : Text(subtitle),
          ),
          ListTile(
            key: const Key('watchToday'),
            leading: const Icon(Icons.today),
            title: const Text('Сегодня'),
            onTap: () => Navigator.pop(c, dayKey(now)),
          ),
          ListTile(
            key: const Key('watchYesterday'),
            leading: const Icon(Icons.history),
            title: const Text('Вчера'),
            onTap: () =>
                Navigator.pop(c, dayKey(now.subtract(const Duration(days: 1)))),
          ),
          ListTile(
            key: const Key('watchPick'),
            leading: const Icon(Icons.edit_calendar),
            title: const Text('Выбрать дату'),
            onTap: () => Navigator.pop(c, '\u0000pick'),
          ),
          ListTile(
            key: const Key('watchLongAgo'),
            leading: const Icon(Icons.blur_on),
            title: const Text('Давно, не помню'),
            subtitle: const Text('отмечу просмотренным, без дневника'),
            onTap: () => Navigator.pop(c, ''),
          ),
        ],
      ),
    ),
  );
  if (r != '\u0000pick' || !context.mounted) return r;
  final d = await showDatePicker(
    context: context,
    initialDate: now,
    firstDate: DateTime(1960),
    lastDate: now,
  );
  return d == null ? null : dayKey(d);
}

/// "13 дек.", "13 дек. 2024".
String dayLabel(String day) {
  final d = DateTime.tryParse(day);
  if (d == null) return 'когда-то';
  final same = d.year == episodeClock().year;
  return DateFormat(same ? 'd MMM' : 'd MMM yyyy', 'ru').format(d);
}

/// "март 2023", "янв – мар 2023", "дек 2025 – янв 2026".
String spanLabel(String from, String to) {
  final a = DateTime.tryParse(from);
  final b = DateTime.tryParse(to);
  if (a == null && b == null) return 'когда-то';
  if (a == null || b == null) {
    return DateFormat('LLLL yyyy', 'ru').format(a ?? b!);
  }
  if (a.year == b.year && a.month == b.month) {
    return from == to
        ? dayLabel(from)
        : DateFormat('LLLL yyyy', 'ru').format(a);
  }
  final m = DateFormat('LLL', 'ru');
  if (a.year == b.year) return '${m.format(a)} – ${m.format(b)} ${a.year}';
  return '${m.format(a)} ${a.year} – ${m.format(b)} ${b.year}';
}

/// "2-й раз".
String timesLabel(int n) => '$n-й раз';
