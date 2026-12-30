/// One whole comic out of several incomplete files of it: which page of one
/// is which of another, and in what order they all stand.
library;

import 'dart:math' as math;

import 'page_fix.dart';

/// A page: which file and which one there, from 0.
typedef PartPage = (int file, int page);

enum PageLike {
  /// The same picture, maybe of another size.
  same,

  /// The same drawing with something changed: both are kept.
  changed,

  /// Another drawing.
  other,
}

class WholeOrder {
  /// The places in order; pages of one place are the same picture.
  final places = <List<PartPage>>[];

  /// Files that are in it, the first one is what it began with.
  final files = <int>[];

  /// Too little in common with the others to know where they go.
  final apart = <int>[];

  /// The same drawings, but nearly all changed: another language or edition.
  final editions = <int>[];

  /// Places where each file has pages of its own and nothing says which go
  /// first.
  int doubtful = 0;

  /// Pages kept beside the ones they differ from a little.
  int changed = 0;
}

/// [looks]: of each file, the looks of its pages ([PageFacts.hash], null when
/// a page does not open). [compare] looks at the two pictures themselves.
Future<WholeOrder> wholeOrder(
  List<List<int?>> looks,
  Future<PageLike> Function(PartPage a, PartPage b) compare, {
  bool Function()? stopped,
}) async {
  final out = WholeOrder();
  if (looks.isEmpty) return out;
  int? look(PartPage p) => looks[p.$1][p.$2];
  final left = [for (var i = 0; i < looks.length; i++) i]
    ..sort((a, b) {
      final d = looks[b].length.compareTo(looks[a].length);
      return d != 0 ? d : a.compareTo(b);
    });
  final first = left.removeAt(0);
  out.files.add(first);
  out.places.addAll([
    for (var i = 0; i < looks[first].length; i++) [(first, i)],
  ]);

  // A file may meet the others only through a third one: round again while
  // something comes.
  for (var more = true; more && left.isNotEmpty;) {
    more = false;
    for (final f in [...left]) {
      if (stopped?.call() ?? false) return out;
      final mine = looks[f];
      final theirs = [for (final l in out.places) look(l.first)];
      final (to, _) = matchPages(
        mine,
        theirs,
        few: true,
        like: (i, j) {
          final d = differ(mine[i]!, theirs[j]!);
          return d <= 10 ? 20.0 - d : -4;
        },
      );
      final how = <int, PageLike>{};
      var same = 0, changed = 0;
      for (final (i, j) in to.indexed) {
        if (j == null) continue;
        if (mine[i] == null || theirs[j] == null) {
          how[i] = PageLike.same;
          continue;
        }
        if (stopped?.call() ?? false) return out;
        final l = how[i] = await compare((f, i), out.places[j].first);
        // An empty page is like any other empty one: it proves nothing.
        if (mine[i] == 0) continue;
        if (l == PageLike.same) same++;
        if (l == PageLike.changed) changed++;
      }
      if (changed > same && changed > 1) {
        left.remove(f);
        out.editions.add(f);
        continue;
      }
      if (same < math.min(2, mine.length)) continue;

      // Broken pages stand for one another only between sure ones.
      final at = <int, int>{
        for (final e in how.entries)
          if (e.value != PageLike.other) e.key: to[e.key]!,
      };
      final next = <List<PartPage>>[];
      var i = 0, j = 0;
      void gap(int toI, int toJ) {
        if (i < toI && j < toJ) out.doubtful++;
        next.addAll(out.places.sublist(j, toJ));
        for (; i < toI; i++) {
          next.add([(f, i)]);
        }
        j = toJ;
      }

      for (final e in (at.entries.toList()..sort((a, b) => a.key - b.key))) {
        gap(e.key, e.value);
        final here = out.places[j++];
        next.add(here);
        if (how[e.key] == PageLike.changed) {
          next.add([(f, i++)]);
          out.changed++;
        } else {
          here.add((f, i++));
        }
      }
      gap(mine.length, out.places.length);
      out.places
        ..clear()
        ..addAll(next);
      left.remove(f);
      out.files.add(f);
      more = true;
    }
  }
  out.apart.addAll(left);
  return out;
}
