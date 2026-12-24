import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/story.dart' show manyWord;
import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../theme.dart';
import 'episode_grid.dart' show episodeWord;
import 'watch_day.dart';

class _Span {
  final TextEditingController from;
  final TextEditingController to;
  String? day; // null = not chosen yet
  int times = 1; // watched it this many times
  _Span(int a, [int? b])
    : from = TextEditingController(text: '$a'),
      to = TextEditingController(text: b == null ? '' : '$b');
  int get a => int.tryParse(from.text) ?? 0;
  int get b => int.tryParse(to.text) ?? 0;
}

/// «Отметить просмотренное»: several spans of episodes, each with its own
/// time (a day, roughly a month, only a year, or "don't remember").
/// True when something was marked.
Future<bool> markWatchedSpans(BuildContext context, Node t) async {
  final r = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _MarkScreen(t: t),
    ),
  );
  return r ?? false;
}

class _MarkScreen extends StatefulWidget {
  final Node t;
  const _MarkScreen({required this.t});

  @override
  State<_MarkScreen> createState() => _MarkScreenState();
}

class _MarkScreenState extends State<_MarkScreen> {
  late final List<_Span> _spans = [_Span(nextEpisode(widget.t))];

  int get _total => progressOf(widget.t).total;

  /// "2 сезон · до 25", "Фильм · до 26"…
  List<(String, int)> get _ends {
    final t = widget.t;
    final parts = t.titleParts;
    return [
      for (final r in t.partRanges)
        (
          r.part.season.isNotEmpty && partLabel(t, r.part).startsWith('Часть')
              ? '${seasonNumber(parts, r.part)} сезон, '
                    '${partLabel(t, r.part).toLowerCase()}'
              : partLabel(t, r.part),
          r.to,
        ),
    ];
  }

  String? _error(_Span s) {
    if (s.from.text.isEmpty || s.to.text.isEmpty) return null;
    if (s.a < 1 || s.b < s.a) return 'проверь номера';
    if (_total > 0 && s.b > _total) return 'всего $_total';
    return null;
  }

  bool _ready(_Span s) =>
      s.a >= 1 && s.b >= s.a && _error(s) == null && s.day != null;

  @override
  Widget build(BuildContext context) {
    final word = episodeWord(widget.t).toLowerCase();
    final ok = _spans.isNotEmpty && _spans.every(_ready);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Отметить просмотренное'),
        actions: [
          TextButton(
            key: const Key('markSave'),
            onPressed: ok ? _save : null,
            child: const Text('ГОТОВО'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
        children: [
          Text(
            'Если смотрел частями в разное время — добавь несколько '
            'отрезков: январь — $word 1–2, февраль — остальное.',
            style: TextStyle(color: NColors.textDim, fontSize: 13),
          ),
          for (final (i, s) in _spans.indexed) _span(i, s, word),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('markAdd'),
            icon: const Icon(Icons.add),
            label: const Text('Ещё отрезок'),
            onPressed: () => setState(() {
              final last = _spans.lastOrNull;
              _spans.add(_Span(last == null || last.b == 0 ? 1 : last.b + 1));
            }),
          ),
        ],
      ),
    );
  }

  Widget _span(int i, _Span s, String word) {
    final err = _error(s);
    final ends = _ends.where((e) => e.$2 >= (s.a < 1 ? 1 : s.a)).toList();
    InputDecoration deco(String label) => InputDecoration(
      labelText: label,
      isDense: true,
      border: const OutlineInputBorder(),
    );
    return Card(
      color: NColors.panel,
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: Key('markFrom_$i'),
                    controller: s.from,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: deco('$word с'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text('—'),
                ),
                Expanded(
                  child: TextField(
                    key: Key('markTo_$i'),
                    controller: s.to,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: deco('по').copyWith(errorText: err),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                IconButton(
                  key: Key('markDel_$i'),
                  tooltip: 'Убрать',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _spans.removeAt(i)),
                ),
              ],
            ),
            if (ends.isNotEmpty)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final (j, (label, to)) in ends.indexed)
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 6),
                        child: ActionChip(
                          key: Key('markEnd_${i}_$j'),
                          label: Text('до конца: $label · $to'),
                          onPressed: () => setState(() => s.to.text = '$to'),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key('markWhen_$i'),
                      icon: const Icon(Icons.event),
                      label: Text(
                        s.day == null
                            ? '${watchWords(widget.t).when}?'
                            : s.day!.isEmpty
                            ? 'не помню когда'
                            : dayLabel(s.day!),
                      ),
                      onPressed: () async {
                        final d = await askWatchDay(context);
                        if (d != null) setState(() => s.day = d);
                      },
                    ),
                  ),
                ),
                if (widget.t.hasParts) ...[
                  IconButton(
                    key: Key('markLess_$i'),
                    tooltip: 'Меньше раз',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.remove),
                    onPressed: s.times > 1
                        ? () => setState(() => s.times--)
                        : null,
                  ),
                  Text(
                    '×${s.times}',
                    key: Key('markTimes_$i'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  IconButton(
                    key: Key('markMore_$i'),
                    tooltip: 'Смотрел ещё раз',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add),
                    onPressed: s.times < 20
                        ? () => setState(() => s.times++)
                        : null,
                  ),
                ],
              ],
            ),
            if (s.times > 1)
              Text(
                'Смотрел ${s.times} ${manyWord(s.times, 'раз', 'раза', 'раз')} — повторы запишутся к частям '
                'этого отрезка (без даты, её можно поправить в части).',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }

  void _save() {
    // In episode order: an earlier span first, so each keeps its own date.
    for (final s in [..._spans]..sort((x, y) => x.a.compareTo(y.a))) {
      markWatched(widget.t, s.a, s.b, day: s.day);
    }
    // ×N: each part of the span gets N−1 rewatches.
    final extra = _spans.where((s) => s.times > 1).toList();
    if (extra.isNotEmpty) {
      final rs = widget.t.partRanges;
      for (final s in extra) {
        for (final r in rs) {
          if (r.to < r.from || r.to < s.a || r.from > s.b) continue;
          for (var k = 1; k < s.times; k++) {
            r.part.rewatches.add('');
          }
        }
      }
      widget.t.titleParts = [for (final r in rs) r.part];
    }
    Navigator.pop(context, true);
  }
}
