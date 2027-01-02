/// The buttons of the filter over what is found, and their sheets: «Тип»,
/// «Оценка», «Жанры», «Автор», «Ещё».
library;

import '../../data/vault.dart' show normTitle;

import 'package:material_ui/material_ui.dart';

import '../../data/makers.dart' show scoreWords;
import '../../data/note_filter.dart';
import '../theme.dart';

/// What one button opens.
enum FilterPart {
  kind('Тип', facets: [Facet.kind]),
  score('Оценка', ranges: [Range.score]),
  marks('Жанры', facets: [Facet.marks]),
  people('Автор', facets: [Facet.people], ranges: [Range.maker]),
  more(
    'Ещё',
    facets: [Facet.status, Facet.age, Facet.langs, Facet.series, Facet.missing],
    ranges: [Range.parts, Range.year, Range.added, Range.seen],
  );

  final String label;
  final List<Facet> facets;
  final List<Range> ranges;
  const FilterPart(
    this.label, {
    this.facets = const [],
    this.ranges = const [],
  });
}

/// A row of buttons, and under it what is chosen, each with its cross.
class FilterBar extends StatelessWidget {
  final NoteFilter filter;
  final FilterPool pool;
  final VoidCallback onChanged;
  final List<FilterPart> parts;

  /// The order of what is found is chosen here too.
  final bool order;

  /// «Сбросить» stands at the chosen and not somewhere above.
  final bool clear;
  const FilterBar({
    super.key,
    required this.filter,
    required this.pool,
    required this.onChanged,
    this.parts = FilterPart.values,
    this.order = true,
    this.clear = true,
  });

  int _of(FilterPart p) {
    var n = 0;
    for (final f in p.facets) {
      final x = filter.picks[f];
      if (x != null) n += x.yes.length + x.no.length;
    }
    n += p.ranges.where(filter.ranges.containsKey).length;
    if (p == FilterPart.score && filter.unrated) n++;
    return n;
  }

  Future<void> _sort(BuildContext context) async {
    final to = await showModalBottomSheet<FoundOrder>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('В каком порядке'), dense: true),
            for (final o in FoundOrder.values)
              ListTile(
                key: Key('order_${o.name}'),
                title: Text(o.label),
                trailing: filter.order == o
                    ? Icon(Icons.check, color: c.accent)
                    : null,
                onTap: () => Navigator.pop(c, o),
              ),
          ],
        ),
      ),
    );
    if (to == null) return;
    filter
      ..order = to
      ..seed = DateTime.now().millisecond + 1;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final said = filter.said;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 44,
          child: ListView(
            key: const Key('filterBar'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            children: [
              if (order)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    key: const Key('filterOrder'),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selected: filter.order != FoundOrder.best,
                    label: filter.order == FoundOrder.best
                        ? const Icon(
                            Icons.swap_vert,
                            size: 18,
                            semanticLabel: 'Порядок',
                          )
                        : Text('⇅ ${filter.order.label}'),
                    onSelected: (_) => _sort(context),
                  ),
                ),
              for (final p in parts)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    key: Key('filter_${p.name}'),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selected: _of(p) > 0,
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_of(p) > 0 ? '${p.label} · ${_of(p)}' : p.label),
                        const Icon(Icons.arrow_drop_down, size: 18),
                      ],
                    ),
                    onSelected: (_) => openFilter(
                      context,
                      filter: filter,
                      pool: pool,
                      part: p,
                      onChanged: onChanged,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (said.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              key: const Key('filterChosen'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              children: [
                for (final x in said)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      key: Key('chosen_${x.said}'),
                      label: Text(x.said),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () {
                        x.drop();
                        onChanged();
                      },
                    ),
                  ),
                if (clear)
                  TextButton(
                    key: const Key('filterClear'),
                    onPressed: () {
                      filter.clear();
                      onChanged();
                    },
                    child: const Text('Сбросить'),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// What is chosen works at once; the button only closes.
Future<void> openFilter(
  BuildContext context, {
  required NoteFilter filter,
  required FilterPool pool,
  required FilterPart part,
  required VoidCallback onChanged,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) =>
      _Sheet(filter: filter, pool: pool, part: part, onChanged: onChanged),
);

class _Sheet extends StatefulWidget {
  final NoteFilter filter;
  final FilterPool pool;
  final FilterPart part;
  final VoidCallback onChanged;
  const _Sheet({
    required this.filter,
    required this.pool,
    required this.part,
    required this.onChanged,
  });

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  NoteFilter get f => widget.filter;

  void _set(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  void _clear() => _set(() {
    widget.part.facets.forEach(f.picks.remove);
    widget.part.ranges.forEach(f.ranges.remove);
    if (widget.part == FilterPart.score) f.unrated = false;
  });

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final found = widget.pool.found(f);
    final alone = part.facets.length + part.ranges.length == 1;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        part == FilterPart.people
                            ? Facet.people.label
                            : !alone
                            ? 'Ещё условия'
                            : part.facets.firstOrNull?.label ??
                                  part.ranges.first.label,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ),
                    TextButton(
                      key: const Key('filterPartClear'),
                      onPressed: _clear,
                      child: const Text('Очистить'),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  key: const Key('filterSheet'),
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  children: [
                    for (final r in part.ranges)
                      if (r == Range.score)
                        _Score(filter: f, set: _set)
                      else if (!r.days)
                        _Numbers(
                          key: Key('range_${r.name}'),
                          range: r,
                          filter: f,
                          set: _set,
                        ),
                    for (final x in part.facets)
                      _Values(
                        key: Key('values_${x.name}'),
                        facet: x,
                        filter: f,
                        pool: widget.pool,
                        set: _set,
                        titled: !alone,
                      ),
                    for (final r in part.ranges)
                      if (r.days)
                        _Days(
                          range: r,
                          filter: f,
                          set: _set,
                          now: widget.pool.v.clock(),
                        ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  children: [
                    if (found.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          widget.pool.kinds(found),
                          key: const Key('filterKinds'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('filterShow'),
                        onPressed: () => Navigator.pop(context),
                        child: Text(
                          found.isEmpty
                              ? 'Ничего не найдётся'
                              : 'Показать ${found.length}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Setter = void Function(VoidCallback change);

Widget _head(String s) => Padding(
  padding: const EdgeInsets.only(top: 14, bottom: 6),
  child: Text(s, style: TextStyle(color: NColors.textDim)),
);

class _Values extends StatefulWidget {
  final Facet facet;
  final NoteFilter filter;
  final FilterPool pool;
  final _Setter set;
  final bool titled;
  const _Values({
    super.key,
    required this.facet,
    required this.filter,
    required this.pool,
    required this.set,
    required this.titled,
  });

  @override
  State<_Values> createState() => _ValuesState();
}

class _ValuesState extends State<_Values> {
  static const _few = 8, _most = 80;
  final _q = TextEditingController();
  bool _all = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// The average beside a name.
  String _stars(String x) {
    if (widget.facet != Facet.people) return '';
    final s = widget.pool.makers[normTitle(x)] ?? 0;
    return s == 0 ? '' : ' ★ ${scoreWords(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final facet = widget.facet, f = widget.filter;
    final all = widget.pool.counts(f, facet);
    if (all.isEmpty) {
      return widget.titled
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'Здесь это ни у чего не записано',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim),
              ),
            );
    }
    final p = f.picks[facet];
    bool on(String x) =>
        (p?.yes.contains(x) ?? false) || (p?.no.contains(x) ?? false);
    final typed = _q.text.trim().toLowerCase();
    final fit = [
      ...all.where((x) => on(x.$1)),
      ...all.where((x) => !on(x.$1)),
    ].where((x) => x.$1.toLowerCase().contains(typed)).toList();
    final most = _all || typed.isNotEmpty ? _most : _few;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.titled) _head(facet.label),
        if (!facet.single && (p?.yes.length ?? 0) > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SegmentedButton<bool>(
              key: Key('any_${facet.name}'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Все сразу')),
                ButtonSegment(value: true, label: Text('Хотя бы один')),
              ],
              selected: {p!.any},
              onSelectionChanged: (s) => widget.set(() => p.any = s.first),
            ),
          ),
        if (all.length > _few)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              key: Key('find_${facet.name}'),
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Найти среди ${all.length}',
                prefixIcon: const Icon(Icons.search, size: 20),
              ),
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (x, n) in fit.take(most))
              FilterChip(
                key: Key('value_$x'),
                label: Text(
                  '$x${_stars(x)} · $n',
                  style: p?.no.contains(x) ?? false
                      ? const TextStyle(decoration: TextDecoration.lineThrough)
                      : null,
                ),
                avatar: p?.no.contains(x) ?? false
                    ? const Icon(Icons.remove, size: 16)
                    : null,
                selected: p?.yes.contains(x) ?? false,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => widget.set(() => f.turn(facet, x)),
              ),
            if (fit.length > most && most == _few)
              ActionChip(
                key: Key('all_${facet.name}'),
                label: Text('Все ${fit.length}'),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _all = true),
              ),
          ],
        ),
        if (fit.length > _most && most == _most)
          _head('Ещё ${fit.length - _most} — найдите по названию'),
        if (facet == Facet.marks)
          _head('Нажать ещё раз — «без этого», третий раз — убрать'),
      ],
    );
  }
}

class _Score extends StatelessWidget {
  final NoteFilter filter;
  final _Setter set;
  const _Score({required this.filter, required this.set});

  @override
  Widget build(BuildContext context) {
    final r = filter.ranges[Range.score];
    final a = (r?.$1 ?? 1).clamp(1, 11);
    // «9–10» kept from before there was an 11 is «9 and better».
    final to10 = (r?.$2 ?? 11).clamp(1, 11),
        b = to10 == 10 && a < 10 ? 11 : to10;
    void to(int x, int y) => set(
      () => x == 1 && y == 11
          ? filter.ranges.remove(Range.score)
          : filter.setRange(Range.score, x, y),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Center(
          child: Text(
            r == null
                ? 'Любая'
                : a == b
                ? '★ $a'
                : b == 11
                ? '★ от $a'
                : '★ от $a до $b',
            key: const Key('scoreSaid'),
            style: const TextStyle(fontSize: 20),
          ),
        ),
        RangeSlider(
          key: const Key('scoreSlider'),
          min: 1,
          max: 11,
          divisions: 10,
          labels: RangeLabels('$a', '$b'),
          values: RangeValues(a.toDouble(), b.toDouble()),
          onChanged: (v) => to(v.start.round(), v.end.round()),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (label, x, y) in const [
              ('11', 11, 11),
              ('10', 10, 10),
              ('9+', 9, 11),
              ('8+', 8, 11),
              ('5–7', 5, 7),
              ('до 4', 1, 4),
            ])
              ChoiceChip(
                key: Key('score_$label'),
                label: Text(label),
                selected: r != null && a == x && b == y,
                onSelected: (on) => on ? to(x, y) : to(1, 11),
              ),
            FilterChip(
              key: const Key('scoreNone'),
              label: const Text('Без оценки'),
              selected: filter.unrated,
              onSelected: (on) => set(() => filter.unrated = on),
            ),
          ],
        ),
      ],
    );
  }
}

class _Numbers extends StatefulWidget {
  final Range range;
  final NoteFilter filter;
  final _Setter set;
  const _Numbers({
    super.key,
    required this.range,
    required this.filter,
    required this.set,
  });

  @override
  State<_Numbers> createState() => _NumbersState();
}

class _NumbersState extends State<_Numbers> {
  late final _from = TextEditingController(text: _now(true));
  late final _to = TextEditingController(text: _now(false));

  String _now(bool from) {
    final r = widget.filter.ranges[widget.range];
    return '${(from ? r?.$1 : r?.$2) ?? ''}';
  }

  @override
  void didUpdateWidget(_Numbers old) {
    super.didUpdateWidget(old);
    // «Очистить» above, not what is being typed.
    if (!widget.filter.ranges.containsKey(widget.range)) {
      if (_from.text.isNotEmpty) _from.clear();
      if (_to.text.isNotEmpty) _to.clear();
    }
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  int? _read(TextEditingController c) => int.tryParse(c.text.trim());

  @override
  Widget build(BuildContext context) {
    final year = widget.range == Range.year;
    final score = widget.range == Range.maker;
    void put(int? a, int? b) {
      _from.text = '${a ?? ''}';
      _to.text = '${b ?? ''}';
      widget.set(() => widget.filter.setRange(widget.range, a, b));
    }

    final r = widget.filter.ranges[widget.range];
    Widget field(String label, TextEditingController c) => Expanded(
      child: TextField(
        key: Key('${widget.range.name}_${c == _from ? 'from' : 'to'}'),
        controller: c,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(isDense: true, labelText: label),
        onChanged: (_) => widget.set(() {
          // A year is not a year until it is typed whole.
          int? whole(int? x) => year && (x ?? 9999) < 1000 ? null : x;
          widget.filter.setRange(
            widget.range,
            whole(_read(_from)),
            whole(_read(_to)),
          );
        }),
      ),
    );
    final now = DateTime.now().year;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _head(widget.range.label),
        Row(
          children: [
            field('От', _from),
            const SizedBox(width: 10),
            field('До', _to),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final (label, a, b)
                in year
                    ? [
                        ('$now', now, now),
                        ('${now - 1}', now - 1, now - 1),
                        ('2020-е', 2020, 2029),
                        ('2010-е', 2010, 2019),
                        ('2000-е', 2000, 2009),
                        ('раньше', null, 1999),
                      ]
                    : score
                    ? const [
                        ('9+', 9, null),
                        ('8+', 8, null),
                        ('7+', 7, null),
                        ('до 5', null, 5),
                      ]
                    : const [
                        ('1', 1, 1),
                        ('до 13', null, 13),
                        ('14–26', 14, 26),
                        ('27–99', 27, 99),
                        ('100+', 100, null),
                      ])
              ChoiceChip(
                key: Key('${widget.range.name}_$label'),
                label: Text(label),
                visualDensity: VisualDensity.compact,
                selected: r != null && r.$1 == a && r.$2 == b,
                onSelected: (on) => on ? put(a, b) : put(null, null),
              ),
          ],
        ),
      ],
    );
  }
}

class _Days extends StatelessWidget {
  final Range range;
  final NoteFilter filter;
  final _Setter set;
  final DateTime now;
  const _Days({
    required this.range,
    required this.filter,
    required this.set,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final r = filter.ranges[range];
    final own = r != null && !((r.$1 ?? 0) < 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _head(range.label),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final MapEntry(key: n, value: said) in dayPresets.entries)
              ChoiceChip(
                key: Key('${range.name}_$n'),
                label: Text('За $said'),
                visualDensity: VisualDensity.compact,
                selected: r?.$1 == -n,
                onSelected: (on) =>
                    set(() => filter.setRange(range, on ? -n : null, null)),
              ),
            ChoiceChip(
              key: Key('${range.name}_own'),
              label: Text(own ? filter.rangeSaid(range)! : 'Свои даты…'),
              visualDensity: VisualDensity.compact,
              selected: own,
              onSelected: (_) async {
                final x = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(1990),
                  lastDate: now,
                  initialDateRange: own && r.$1 != null && r.$2 != null
                      ? DateTimeRange(start: dayOf(r.$1!), end: dayOf(r.$2!))
                      : null,
                );
                if (x == null) return;
                set(
                  () => filter.setRange(
                    range,
                    dayNumber(x.start),
                    dayNumber(x.end),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}
