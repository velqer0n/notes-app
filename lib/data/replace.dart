/// «Найти и заменить» in one note or story: its text, sections, blocks,
/// chapters and their names.
library;

import 'models.dart';
import 'story.dart';

/// One found place.
class ReplaceHit {
  /// Where it is, in words: «Текст», «Глава 3».
  final String where;

  /// The line around it: before, the found itself, after.
  final String before, found, after;

  /// What stands there instead when replaced.
  final String now;

  /// Inside `[[a link]]`: replaced, it may lead nowhere.
  final bool link;

  final int _spot, _start;
  const ReplaceHit._(
    this.where,
    this.before,
    this.found,
    this.after,
    this.now,
    this.link,
    this._spot,
    this._start,
  );
}

/// A piece of text of the note, and how to put it back changed.
class _Spot {
  final String where, text;
  final void Function(String v) put;
  _Spot(this.where, this.text, this.put);
}

class NoteReplace {
  final Node node;
  final String what, to;
  final bool wholeWord, matchCase;

  final _spots = <_Spot>[];
  final hits = <ReplaceHit>[];
  late final List<Section> _parts;
  final _touched = <Section>{};

  NoteReplace(
    this.node,
    this.what,
    this.to, {
    this.wholeWord = false,
    this.matchCase = false,
  }) {
    _parts = isStory(node) ? storyParts(node) : node.sections;
    if (what.isEmpty) return;
    _collect();
    for (final (i, s) in _spots.indexed) {
      for (final at in _places(s.text)) {
        hits.add(_hit(i, s, at));
      }
    }
  }

  void _collect() {
    final story = isStory(node);
    void add(String where, String text, void Function(String) put) {
      if (text.isNotEmpty) _spots.add(_Spot(where, text, put));
    }

    if (node.type == NodeType.checklist) {
      final items = node.items;
      for (final (i, x) in items.indexed) {
        add('Пункт ${i + 1}', x.text, (v) {
          x.text = v;
          node.items = items;
        });
      }
    }
    add(story ? 'Описание' : 'Текст', node.text, (v) => node.text = v);
    for (final (i, s) in _parts.indexed) {
      final where = story
          ? partName(i, s)
          : s.isFlow
          ? 'Текст'
          : s.title;
      add('$where — название', s.title, (v) {
        s.title = v;
        _touched.add(s);
      });
      for (final b in s.blocks) {
        void put(void Function() f) {
          // An old section has no blocks of its own yet.
          final all = s.blocks;
          f();
          if (!s.hasBlocks) s.blocks = all;
          _touched.add(s);
        }

        if (b.kind == BlockKind.toggle || b.kind == BlockKind.quote) {
          add(where, b.ref, (v) => put(() => _live(s, b).ref = v));
        }
        add(where, b.text, (v) {
          if (s.hasBlocks) return put(() => _live(s, b).text = v);
          s.text = v;
          _touched.add(s);
        });
      }
      if (story && s.draft.isNotEmpty) {
        add('$where — черновик', s.draft, (v) {
          s.draft = v;
          _touched.add(s);
        });
      }
    }
  }

  static Block _live(Section s, Block b) =>
      s.blocks.firstWhere((x) => x.id == b.id, orElse: () => b);

  static final _letter = RegExp(r'[\p{L}\p{N}_]', unicode: true);
  static bool _word(String s, int i) =>
      i >= 0 && i < s.length && _letter.hasMatch(s[i]);

  Iterable<int> _places(String text) sync* {
    // A few letters change their length in small case: then as they are.
    final low = matchCase ? text : text.toLowerCase();
    final same = low.length == text.length;
    final t = same ? low : text;
    final q = matchCase || !same ? what : what.toLowerCase();
    var at = t.indexOf(q);
    while (at >= 0) {
      final end = at + q.length;
      final ok =
          !wholeWord ||
          !(_word(text, at) && _word(text, at - 1)) &&
              !(_word(text, end - 1) && _word(text, end));
      if (ok) yield at;
      at = t.indexOf(q, ok ? end : at + 1);
    }
  }

  /// [to], beginning with a capital where the found word did.
  String _as(String found) {
    if (matchCase || to.isEmpty || found.isEmpty) return to;
    final a = found[0], q = what[0], b = to[0];
    final raised = a != q && a == q.toUpperCase();
    return raised ? b.toUpperCase() + to.substring(1) : to;
  }

  ReplaceHit _hit(int i, _Spot s, int at) {
    final t = s.text, end = at + what.length;
    var from = t.lastIndexOf('\n', at == 0 ? 0 : at - 1) + 1;
    if (at == 0) from = 0;
    var till = t.indexOf('\n', end);
    if (till < 0) till = t.length;
    if (at - from > 40) from = t.indexOf(' ', at - 40).clamp(at - 40, at);
    if (till - end > 60) till = end + 60;
    final open = t.lastIndexOf('[[', at), close = t.lastIndexOf(']]', at);
    final found = t.substring(at, end);
    return ReplaceHit._(
      s.where,
      t.substring(from, at).replaceAll('\t', ' | ').trimLeft(),
      found,
      t.substring(end, till).replaceAll('\t', ' | ').trimRight(),
      _as(found),
      open > close && !t.substring(open, at).contains('\n'),
      i,
      at,
    );
  }

  /// Replaces what [chosen] says (indexes in [hits]); how many were done.
  int apply(Set<int> chosen) {
    final by = <int, List<ReplaceHit>>{};
    for (final (i, h) in hits.indexed) {
      if (chosen.contains(i)) (by[h._spot] ??= []).add(h);
    }
    if (by.isEmpty) return 0;
    final marks = isStory(node) ? marksOf(node) : const <StoryMark>[];
    for (final MapEntry(key: i, value: list) in by.entries) {
      final s = _spots[i];
      final b = StringBuffer();
      var at = 0;
      for (final h in list) {
        b
          ..write(s.text.substring(at, h._start))
          ..write(h.now);
        at = h._start + h.found.length;
      }
      b.write(s.text.substring(at));
      s.put(b.toString());
    }
    if (_touched.isNotEmpty) {
      final now = DateTime.now();
      for (final (i, s) in _parts.indexed) {
        if (!_touched.contains(s)) continue;
        if (isStory(node)) {
          s.write(s.blocks, now);
          _moveMarks(marks, s, i);
        } else if (s.hasBlocks) {
          // The words for the search follow the blocks.
          s.blocks = s.blocks;
        }
      }
      node.sections = _parts;
      if (marks.isNotEmpty) setMarks(node, marks);
    }
    return by.values.fold(0, (a, l) => a + l.length);
  }

  /// Highlights and bookmarks hold on by their words: these change too.
  void _moveMarks(List<StoryMark> marks, Section s, int part) {
    final mine = marks.where((m) => m.part == s.id && m.quote.isNotEmpty);
    if (mine.isEmpty) return;
    final items = storyItems(s, part);
    for (final m in mine) {
      if (m.find(items) != null) continue;
      final was = m.quote;
      final b = StringBuffer();
      var at = 0;
      for (final p in _places(was)) {
        b
          ..write(was.substring(at, p))
          ..write(_as(was.substring(p, p + what.length)));
        at = p + what.length;
      }
      b.write(was.substring(at));
      m.quote = b.toString();
      if (m.find(items) == null) m.quote = was;
    }
  }
}
