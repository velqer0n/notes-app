/// Chapters outside of the count: a prologue, «0», «12.5», an extra, an
/// ending. They are read, rated and told about like the others.
library;

import 'episodes.dart';
import 'manga.dart';
import 'models.dart';
import 'title_parts.dart' show isRead;

class ExtraChapter {
  final String id;

  /// Lies here with its pages; null = written down by hand.
  final Chapter? chapter;
  final String name;
  final bool read;
  final EpisodeMark mark;
  const ExtraChapter(this.id, this.chapter, this.name, this.read, this.mark);

  /// «4.5»: between the numbered ones, a tap marks it as theirs does.
  bool get between => (double.tryParse(chapter?.number ?? '') ?? 0) > 0;

  /// What fits in a circle.
  String get short {
    final no = chapter?.number ?? '';
    if (no.isNotEmpty) return no;
    final own = chapter?.name.trim() ?? '';
    final s = own.isEmpty ? name.trim() : own;
    // Two of one name are told by their volumes, or by their order.
    final n = [
      for (final x in [s, name.trim()])
        ?RegExp(r'\d+(?:[.,]\d+)?\s*$').firstMatch(x)?[0]?.trim(),
      chapter?.volume ?? '',
    ].first;
    final head = s.characters3;
    return n.isEmpty || head.endsWith(n) ? head : '$head$n';
  }
}

extension on String {
  String get characters3 => String.fromCharCodes(runes.take(3));
}

bool _counted(Chapter c) => (int.tryParse(c.number) ?? 0) > 0;

Map<String, dynamic> _all(Node n) => {
  if (n.data['xeps'] case final Map m)
    for (final e in m.entries) '${e.key}': e.value,
};

/// Of a title that is read: in the order of its chapters, then those written
/// down by hand.
List<ExtraChapter> extraChapters(Node n) {
  if (!isRead(n) && n.data['chapters'] == null) return const [];
  final kept = _all(n);
  EpisodeMark mark(String id) =>
      EpisodeMark.fromJson((kept[id] as Map?)?['m'] as Map? ?? const {});
  final here = [
    for (final c in chaptersOf(n))
      if (c.of.isEmpty && !_counted(c)) c,
  ];
  final times = <String, int>{};
  String called(Chapter c) {
    final no = times[c.label] = (times[c.label] ?? 0) + 1;
    return no == 1 ? c.label : '${c.label} $no';
  }

  return [
    for (final c in here) ExtraChapter(c.id, c, called(c), c.read, mark(c.id)),
    for (final MapEntry(:key, :value) in kept.entries)
      if (value is Map && value['name'] != null)
        ExtraChapter(
          key,
          null,
          '${value['name']}',
          value['read'] == true,
          mark(key),
        ),
  ];
}

/// All that lie here are such: there is nothing to count by numbers.
bool onlyExtras(Node n) {
  final list = [
    for (final c in chaptersOf(n))
      if (c.of.isEmpty) c,
  ];
  return list.isNotEmpty && !list.any(_counted);
}

void _keep(Node n, String id, Map<String, dynamic>? v) {
  final all = _all(n);
  v == null || v.isEmpty ? all.remove(id) : all[id] = v;
  all.isEmpty ? n.data.remove('xeps') : n.data['xeps'] = all;
}

/// Writes one down by hand.
void addExtraChapter(Node n, String name) =>
    _keep(n, newId(), {'name': name.trim()});

void removeExtraChapter(Node n, String id) => _keep(n, id, null);

void readExtraChapter(Node n, ExtraChapter e, bool read) {
  if (e.chapter case final c?) return markChapters(n, {c.id}, read);
  _keep(n, e.id, {
    ...?(_all(n)[e.id] as Map?)?.cast<String, dynamic>(),
    'read': read,
  });
}

/// «4.5» goes along when all from [from] to [to] are marked at once.
void readBetween(Node n, int from, int to, bool read) => markChapters(n, {
  for (final e in extraChapters(n))
    if (e.between &&
        double.parse(e.chapter!.number) > from - 1 &&
        double.parse(e.chapter!.number) < to + 1)
      e.chapter!.id,
}, read);

void markExtraChapter(Node n, ExtraChapter e, EpisodeMark m) {
  final was = {...?(_all(n)[e.id] as Map?)?.cast<String, dynamic>()};
  m.isEmpty ? was.remove('m') : was['m'] = m.toJson();
  _keep(n, e.id, was);
}
