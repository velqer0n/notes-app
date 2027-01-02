/// How the chapters of a title that is read are laid out: a volume is a line,
/// a long one goes by tens, and what is read or far ahead is folded.
library;

import 'episodes.dart';
import 'manga.dart';
import 'models.dart';
import 'title_parts.dart';

/// A line of circles: chapters [from]..[to] of the title's own count.
typedef ChapterRow = ({int from, int to});

class ChapterVolume {
  /// «Том 7»; '' = the title has no volumes.
  final String label;
  final int from, to;

  /// What its first chapter is called by.
  final int first;

  /// Its place among the title's parts; -1 = told by the chapters' names.
  final int part;
  const ChapterVolume(this.label, this.from, this.to, this.first, this.part);

  int get length => to - from + 1;
  int shown(int i) => i - from + first;

  /// A volume of 20 chapters or less is one line; others go by tens, each
  /// ending in a round number.
  List<ChapterRow> get rows {
    if (length <= 0) return const [];
    if (label.isNotEmpty && length <= 20) return [(from: from, to: to)];
    final out = <ChapterRow>[];
    for (var a = from; a <= to;) {
      final end = a + (10 - shown(a) % 10) % 10;
      out.add((from: a, to: end > to ? to : end));
      a = end + 1;
    }
    return out;
  }
}

/// The volumes of [t]: its parts, or what its chapters say, or one without a
/// name over all [count] chapters.
List<ChapterVolume> chapterVolumes(Node t, int count) {
  if (t.hasParts) {
    return [
      for (final (i, r) in t.partRanges.indexed)
        ChapterVolume(
          _volumeWord(partLabel(t, r.part)),
          r.from,
          r.to,
          firstNumber(t, r),
          i,
        ),
    ];
  }
  final whole = [ChapterVolume('', 1, count, 1, -1)];
  // One count through all the volumes, or there is nothing to go by.
  if (lastChapterNumber(t) == 0) return whole;
  final of = <int, String>{
    for (final c in chaptersOf(t))
      if (c.volume.isNotEmpty) ?int.tryParse(c.number): c.volume,
  };
  final out = <ChapterVolume>[];
  final seen = <String>{};
  for (var i = 1; i <= count;) {
    final v = of[i] ?? '';
    var b = i;
    while (b < count && (of[b + 1] ?? '') == v) {
      b++;
    }
    // A volume in two pieces: the names are not to be trusted.
    if (v.isNotEmpty && !seen.add(v)) return whole;
    out.add(ChapterVolume(v.isEmpty ? '' : 'Том $v', i, b, i, -1));
    i = b + 1;
  }
  return seen.isEmpty ? whole : out;
}

/// «7 том» stands in a column better as «Том 7».
String _volumeWord(String label) {
  final m = RegExp(r'^(\d+) том$').firstMatch(label);
  return m == null ? label : 'Том ${m[1]}';
}

/// Lines folded into one: whole [volumes] (their places), or some tens of one.
typedef ChapterFold = ({
  List<int> volumes,
  List<ChapterRow> rows,
  bool whole,
  bool read,
});

/// What stands on the screen, in order: a fold, or a line of a volume.
typedef ChapterPiece = ({int volume, ChapterRow? row, ChapterFold? fold});

/// Up to this many chapters nothing is folded.
const chaptersUnfolded = 30;

/// The lines that are open by themselves: where one reads now, with about
/// forty chapters ahead, and those begun and left.
Set<int> openRows(Node t, List<ChapterVolume> volumes) {
  final rows = [for (final v in volumes) ...v.rows];
  final count = rows.fold(0, (a, r) => a + r.to - r.from + 1);
  if (count <= chaptersUnfolded) return {for (final r in rows) r.from};
  final out = <int>{};
  final next = nextEpisode(t);
  var ahead = 0;
  for (final r in rows) {
    final n = r.to - r.from + 1;
    final seen = watchedIn(t, r.from, r.to);
    if (seen > 0 && seen < n) out.add(r.from);
    if (r.to < next || seen == n) continue;
    if (ahead < 40) out.add(r.from);
    ahead += n;
  }
  return out;
}

/// [volumes] as they stand, with all but the [open] lines folded.
List<ChapterPiece> chapterPieces(
  Node t,
  List<ChapterVolume> volumes,
  Set<int> open,
) {
  bool read(ChapterRow r) => watchedIn(t, r.from, r.to) == r.to - r.from + 1;

  /// Folded as a whole, and read or not read; null = something is open.
  bool? folded(ChapterVolume v) {
    final rows = v.rows;
    if (rows.isEmpty || rows.any((r) => open.contains(r.from))) return null;
    final first = read(rows.first);
    return rows.every((r) => read(r) == first) ? first : null;
  }

  final out = <ChapterPiece>[];
  for (var v = 0; v < volumes.length; v++) {
    final state = folded(volumes[v]);
    if (state != null) {
      var last = v;
      while (last + 1 < volumes.length && folded(volumes[last + 1]) == state) {
        last++;
      }
      out.add((
        volume: v,
        row: null,
        fold: (
          volumes: [for (var i = v; i <= last; i++) i],
          rows: [for (var i = v; i <= last; i++) ...volumes[i].rows],
          whole: true,
          read: state,
        ),
      ));
      v = last;
      continue;
    }
    final rows = volumes[v].rows;
    // Nothing in it yet (announced): still a line.
    if (rows.isEmpty) out.add((volume: v, row: null, fold: null));
    for (var i = 0; i < rows.length; i++) {
      if (open.contains(rows[i].from)) {
        out.add((volume: v, row: rows[i], fold: null));
        continue;
      }
      final state = read(rows[i]);
      var last = i;
      while (last + 1 < rows.length &&
          !open.contains(rows[last + 1].from) &&
          read(rows[last + 1]) == state) {
        last++;
      }
      out.add((
        volume: v,
        row: null,
        fold: (
          volumes: [v],
          rows: rows.sublist(i, last + 1),
          whole: false,
          read: state,
        ),
      ));
      i = last;
    }
  }
  return out;
}
