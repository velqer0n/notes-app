import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';

/// "Когда смотрел?" for marking many episodes at once. Returns the day
/// (yyyy-MM-dd), '' for "long ago, don't remember" (nothing goes into the
/// diary), or null when cancelled.
Future<String?> askWatchDay(
  BuildContext context, {
  String? title,
  String? subtitle,
  bool read = false,
}) async {
  final now = episodeClock();
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                title ?? (read ? 'Когда прочитано?' : 'Когда смотрел?'),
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
              onTap: () => Navigator.pop(
                c,
                dayKey(now.subtract(const Duration(days: 1))),
              ),
            ),
            ListTile(
              key: const Key('watchPick'),
              leading: const Icon(Icons.edit_calendar),
              title: const Text('Выбрать дату'),
              onTap: () => Navigator.pop(c, '\u0000pick'),
            ),
            ListTile(
              key: const Key('watchMonth'),
              leading: const Icon(Icons.calendar_month),
              title: const Text('Примерно месяц'),
              subtitle: const Text('например, январь 2025'),
              onTap: () => Navigator.pop(c, '\u0000month'),
            ),
            ListTile(
              key: const Key('watchYear'),
              leading: const Icon(Icons.calendar_today_outlined),
              title: const Text('Только год'),
              onTap: () => Navigator.pop(c, '\u0000year'),
            ),
            ListTile(
              key: const Key('watchLongAgo'),
              leading: const Icon(Icons.blur_on),
              title: const Text('Давно, не помню'),
              subtitle: Text(
                'отмечу ${read ? 'прочитанным' : 'просмотренным'}, без дневника',
              ),
              onTap: () => Navigator.pop(c, ''),
            ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !r.startsWith('\u0000') || !context.mounted) return r;
  if (r == '\u0000month') return pickMonth(context);
  if (r == '\u0000year') return pickYear(context);
  final d = await showDatePicker(
    context: context,
    initialDate: now,
    firstDate: DateTime(1960),
    lastDate: now,
  );
  return d == null ? null : dayKey(d);
}

/// A month, roughly: "yyyy-MM", or null when cancelled.
Future<String?> pickMonth(BuildContext context) {
  final now = episodeClock();
  var year = now.year;
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Row(
          children: [
            IconButton(
              key: const Key('pickYearPrev'),
              icon: const Icon(Icons.chevron_left),
              onPressed: () => set(() => year--),
            ),
            Expanded(child: Text('$year', textAlign: TextAlign.center)),
            IconButton(
              key: const Key('pickYearNext'),
              icon: const Icon(Icons.chevron_right),
              onPressed: year >= now.year ? null : () => set(() => year++),
            ),
          ],
        ),
        content: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var m = 1; m <= 12; m++)
              ActionChip(
                key: Key('pickMonth_$m'),
                label: Text(DateFormat.LLLL('ru').format(DateTime(2000, m))),
                onPressed: year == now.year && m > now.month
                    ? null
                    : () => Navigator.pop(
                        c,
                        '$year-${m.toString().padLeft(2, '0')}',
                      ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Only the year: "yyyy", or null when cancelled.
Future<String?> pickYear(BuildContext context) {
  final now = episodeClock().year;
  return showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('В каком году?'),
      children: [
        SizedBox(
          width: 280,
          height: 320,
          child: ListView(
            children: [
              for (var y = now; y >= 1970; y--)
                ListTile(
                  key: Key('pickYear_$y'),
                  title: Text('$y'),
                  onTap: () => Navigator.pop(c, '$y'),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The first day of a diary day, which can be rough: "2025", "2025-01"
/// or "2025-01-15".
DateTime? dayStart(String day) {
  final p = day.split('-').map(int.tryParse).toList();
  if (p.isEmpty || p.any((x) => x == null) || day.length < 4) return null;
  return DateTime(p[0]!, p.length > 1 ? p[1]! : 1, p.length > 2 ? p[2]! : 1);
}

/// "13 дек.", "13 дек. 2024", "январь 2025", "2025 г.".
String dayLabel(String day) {
  final d = dayStart(day);
  if (d == null) return 'когда-то';
  if (day.length == 4) return '$day г.';
  if (day.length == 7) return DateFormat('LLLL yyyy', 'ru').format(d);
  final same = d.year == episodeClock().year;
  return DateFormat(same ? 'd MMM' : 'd MMM yyyy', 'ru').format(d);
}

/// "март 2023", "янв – мар 2023", "дек 2025 – янв 2026".
String spanLabel(String from, String to) {
  if (from == to && from.isNotEmpty) return dayLabel(from);
  if (from.length == 4 || to.length == 4) {
    final ya = from.length >= 4 ? from.substring(0, 4) : '';
    final yb = to.length >= 4 ? to.substring(0, 4) : '';
    if (ya.isEmpty || yb.isEmpty || ya == yb) {
      return '${ya.isEmpty ? yb : ya} г.';
    }
    return '$ya – $yb';
  }
  final a = dayStart(from);
  final b = dayStart(to);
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
