import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

const _weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

int _weeks(DateTime month) =>
    (month.weekday - 1 + DateTime(month.year, month.month + 1, 0).day + 6) ~/ 7;

/// The day a calendar shows when it comes to [month]: the same day as in
/// [now] when it is that month, else the first.
DateTime dayIn(DateTime month, DateTime now) =>
    month.year == now.year && month.month == now.month
    ? DateUtils.dateOnly(now)
    : DateTime(month.year, month.month);

/// Months turned with a finger or the arrows. A tap on the name shows the
/// whole year, days with something in them marked.
class MonthPager extends StatefulWidget {
  final DateTime month, today, selected;

  /// The chosen day; its month is shown.
  final ValueChanged<DateTime> onPick;

  /// What stands in the square of a day under its number; the square itself
  /// is drawn here.
  final Widget Function(BuildContext context, DateTime day) cell;
  final double cellHeight;

  /// Days of a year with something in them and how much (0…1).
  final Map<DateTime, double> Function(int year) marks;

  /// A line over the year («124 серии · 48 ч»).
  final String Function(int year)? yearText;

  /// Keys of the days and the arrows: 'day_5', 'prevMonth'.
  final String dayKeys, prevKey, nextKey;
  const MonthPager({
    super.key,
    required this.month,
    required this.today,
    required this.selected,
    required this.onPick,
    required this.cell,
    required this.marks,
    this.yearText,
    this.cellHeight = 48,
    this.dayKeys = 'day_',
    this.prevKey = 'prevMonth',
    this.nextKey = 'nextMonth',
  });

  @override
  State<MonthPager> createState() => _MonthPagerState();
}

class _MonthPagerState extends State<MonthPager> {
  static int _index(DateTime m) => m.year * 12 + m.month - 1;
  static DateTime _month(int i) => DateTime(i ~/ 12, i % 12 + 1);

  late final _c = PageController(initialPage: _index(widget.month));
  late int _shown = _index(widget.month);

  @override
  void didUpdateWidget(MonthPager old) {
    super.didUpdateWidget(old);
    final to = _index(widget.month);
    if (to == _shown) return;
    final far = (to - _shown).abs() > 1;
    _shown = to;
    if (!_c.hasClients) return;
    if (far) {
      // After this frame: the turn tells the parent while it builds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _c.hasClients) _c.jumpToPage(to);
      });
    } else {
      unawaited(_go(to));
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// Turning by itself, to a month chosen already: those passed on the way
  /// are not chosen.
  int _going = 0;

  Future<void> _go(int i) async {
    _going++;
    try {
      await _c.animateToPage(
        i,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    } finally {
      _going--;
    }
  }

  void _step(int by) => widget.onPick(dayIn(_month(_shown + by), widget.today));

  void _turned(int i) {
    if (i == _shown || _going > 0) return;
    setState(() => _shown = i);
    widget.onPick(dayIn(_month(i), widget.today));
  }

  Future<void> _year() async {
    final m = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _YearSheet(
        year: _month(_shown).year,
        month: _month(_shown),
        today: widget.today,
        marks: widget.marks,
        text: widget.yearText,
      ),
    );
    if (m != null && mounted) widget.onPick(dayIn(m, widget.today));
  }

  @override
  Widget build(BuildContext context) {
    final month = _month(_shown);
    final far = widget.selected != widget.today;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              key: Key(widget.prevKey),
              tooltip: 'Прошлый месяц',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => _step(-1),
            ),
            Expanded(
              child: TextButton(
                key: const Key('monthName'),
                onPressed: _year,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        toBeginningOfSentenceCase(
                          DateFormat('LLLL yyyy', 'ru').format(month),
                        ),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18, color: NColors.text),
                      ),
                    ),
                    Icon(Icons.expand_more, color: NColors.textDim),
                  ],
                ),
              ),
            ),
            if (far)
              TextButton(
                key: const Key('toToday'),
                onPressed: () => widget.onPick(widget.today),
                child: const Text('Сегодня'),
              ),
            IconButton(
              key: Key(widget.nextKey),
              tooltip: 'Следующий месяц',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _step(1),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            children: [
              for (final (i, n) in _weekdays.indexed)
                Expanded(
                  child: Text(
                    n,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: i > 4 ? context.accent : NColors.textDim,
                    ),
                  ),
                ),
            ],
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: _weeks(month) * widget.cellHeight,
          child: PageView.builder(
            key: const Key('monthPages'),
            controller: _c,
            onPageChanged: _turned,
            itemBuilder: (c, i) => OverflowBox(
              alignment: Alignment.topCenter,
              maxHeight: 6 * widget.cellHeight,
              child: _grid(c, _month(i)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _grid(BuildContext context, DateTime month) {
    final lead = month.weekday - 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var w = 0; w < _weeks(month); w++)
            Row(
              children: [
                for (var wd = 0; wd < 7; wd++)
                  Expanded(
                    child: _square(
                      context,
                      month,
                      DateTime(month.year, month.month, w * 7 + wd - lead + 1),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _square(BuildContext context, DateTime month, DateTime d) {
    final inside = d.month == month.month;
    final on = inside && d == widget.selected;
    final body = Container(
      height: widget.cellHeight - 2,
      margin: const EdgeInsets.all(1),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: on ? NColors.panelLight : null,
        borderRadius: BorderRadius.circular(6),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: on
            ? Border.all(color: NColors.text, width: 2)
            : d == widget.today
            ? Border.all(color: context.accent, width: 1.5)
            : null,
      ),
      child: widget.cell(context, d),
    );
    return InkWell(
      // Only of the month itself: its neighbour has the same numbers.
      key: inside && _index(month) == _shown
          ? Key('${widget.dayKeys}${d.day}')
          : null,
      borderRadius: BorderRadius.circular(6),
      onTap: () => widget.onPick(d),
      child: inside ? body : Opacity(opacity: 0.35, child: body),
    );
  }
}

class _YearSheet extends StatefulWidget {
  final int year;
  final DateTime month, today;
  final Map<DateTime, double> Function(int year) marks;
  final String Function(int year)? text;
  const _YearSheet({
    required this.year,
    required this.month,
    required this.today,
    required this.marks,
    this.text,
  });

  @override
  State<_YearSheet> createState() => _YearSheetState();
}

class _YearSheetState extends State<_YearSheet> {
  late int _year = widget.year;
  late var _marks = widget.marks(_year);
  late String _text = widget.text?.call(_year) ?? '';

  void _turn(int by) => setState(() {
    _year += by;
    _marks = widget.marks(_year);
    _text = widget.text?.call(_year) ?? '';
  });

  @override
  Widget build(BuildContext context) => SafeArea(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 200) _turn(v < 0 ? 1 : -1);
      },
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  key: const Key('yearPrev'),
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _turn(-1),
                ),
                Expanded(
                  child: Text(
                    '$_year',
                    key: const Key('yearShown'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
                IconButton(
                  key: const Key('yearNext'),
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _turn(1),
                ),
              ],
            ),
            if (_text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _text,
                  key: const Key('yearText'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
            for (var row = 0; row < 4; row++)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 1; i <= 3; i++)
                    Expanded(child: _mini(context, row * 3 + i)),
                ],
              ),
          ],
        ),
      ),
    ),
  );

  Widget _mini(BuildContext context, int m) {
    final month = DateTime(_year, m);
    final on = month == widget.month;
    return InkWell(
      key: Key('pickMonth_$m'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.pop(context, month),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            Text(
              toBeginningOfSentenceCase(DateFormat('LLLL', 'ru').format(month)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: on ? FontWeight.w700 : null,
                color: on ? context.accent : NColors.text,
              ),
            ),
            const SizedBox(height: 4),
            AspectRatio(
              aspectRatio: 7 / 6,
              child: CustomPaint(
                painter: _MiniMonth(
                  month,
                  _marks,
                  widget.today,
                  context.accent,
                  NColors.panelLight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A month as small squares: the more there was, the brighter.
class _MiniMonth extends CustomPainter {
  final DateTime month, today;
  final Map<DateTime, double> marks;
  final Color on, off;
  _MiniMonth(this.month, this.marks, this.today, this.on, this.off);

  @override
  void paint(Canvas c, Size size) {
    final s = size.width / 7;
    final lead = month.weekday - 1;
    final n = DateTime(month.year, month.month + 1, 0).day;
    for (var i = 0; i < n; i++) {
      final at = i + lead;
      final d = DateTime(month.year, month.month, i + 1);
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(at % 7 * s + 1, at ~/ 7 * s + 1, s - 2, s - 2),
        Radius.circular(s / 5),
      );
      final k = marks[d];
      c.drawRRect(
        r,
        Paint()
          ..color = k == null
              ? off
              : Color.lerp(off, on, 0.35 + 0.65 * k.clamp(0, 1))!,
      );
      if (d == today) {
        c.drawRRect(
          r,
          Paint()
            ..color = on
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_MiniMonth old) =>
      old.month != month || old.marks != marks || old.on != on;
}

/// Days turned with a finger over what is under the calendar.
class DaySwipe extends StatelessWidget {
  final DateTime day;
  final ValueChanged<DateTime> onPick;
  final Widget child;
  const DaySwipe({
    super.key,
    required this.day,
    required this.onPick,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragEnd: (d) {
      final v = d.primaryVelocity ?? 0;
      if (v.abs() < 200) return;
      onPick(DateTime(day.year, day.month, day.day + (v < 0 ? 1 : -1)));
    },
    child: child,
  );
}
