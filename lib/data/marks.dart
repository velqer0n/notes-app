/// Bold, italics, highlights and headings of a note's text. They are kept in
/// the text itself — `**жирный**`, `*курсив*`, `==выделено==`, `# Заголовок`
/// — so the search, copies and older versions go on reading it. They mean
/// something only in a note where they were turned on ([MarkedNode.marked]):
/// stars in the old ones stay stars.
library;

import 'dart:math' as math;

import 'models.dart';

extension MarkedNode on Node {
  bool get marked => data['marks'] == true;

  /// The text as it is read, without the signs.
  String get readText => marked ? cleanMarks(text) : text;

  /// What section [s] of it says, without the signs.
  String wordsOf(Section s) => !marked
      ? s.text
      : [for (final b in s.blocks) markedIn(b) ? cleanMarks(b.words) : b.words]
            .where((x) => x.isNotEmpty)
            .join('\n\n');
}

/// Whether the signs mean something in [b]: in a table a star is a star.
bool markedIn(Block b) =>
    b.kind == BlockKind.text ||
    b.kind == BlockKind.toggle ||
    b.kind == BlockKind.quote;

enum MarkKind { bold, italic, high }

/// What stands before the words of a highlight of another colour; the first
/// has none.
const highSigns = ['', '🟢', '🔵', '🔴'];

/// One pair of signs: `[start, open)` and `[close, end)`, words between.
class MarkPair {
  final MarkKind kind;
  final int start, open, close, end;

  /// Index in [highSigns].
  final int color;
  const MarkPair(
    this.kind,
    this.start,
    this.open,
    this.close,
    this.end, [
    this.color = 0,
  ]);
}

/// A piece of text with one look; [sign] = the signs themselves.
class MarkPiece {
  final int start, end;
  final bool bold, italic, sign;

  /// Colour of the highlight, null = none.
  final int? high;

  /// 1 or 2 in a heading, else 0.
  final int head;
  const MarkPiece(
    this.start,
    this.end, {
    this.bold = false,
    this.italic = false,
    this.sign = false,
    this.high,
    this.head = 0,
  });
  bool get plain => !bold && !italic && !sign && high == null && head == 0;
}

final _headRe = RegExp(r'^(#{1,2}) (?=\S)');
final _links = RegExp(r'\[\[[^\[\]\n]{1,120}\]\]|https?://\S+|www\.\S+');

/// 1 or 2 when [line] is a heading, else 0.
int headOf(String line) => _headRe.firstMatch(line)?[1]!.length ?? 0;

bool _space(String s, int i) => i < 0 || i >= s.length || s[i].trim().isEmpty;
bool _digit(String s, int i) {
  if (i < 0 || i >= s.length) return false;
  final c = s.codeUnitAt(i);
  return c >= 0x30 && c <= 0x39;
}

/// The pairs of one [line], those inside others too; [at] is where it stands
/// in the whole text.
List<MarkPair> _pairs(String line, int at) {
  final out = <MarkPair>[];
  if (!line.contains('*') && !line.contains('==')) return out;
  // Signs in an address are part of it.
  final skip = List<int>.filled(line.length, 0);
  for (final m in _links.allMatches(line)) {
    // Stars closing a bold address do not belong to it.
    var to = m.end;
    while (to > m.start && (line[to - 1] == '*' || line[to - 1] == '=')) {
      to--;
    }
    skip.fillRange(m.start, to, to);
  }
  int run(int i) {
    var n = 0;
    while (i + n < line.length && line[i + n] == '*') {
      n++;
    }
    return n;
  }

  /// Where the sign of [len] stars closing the one before [from] stands.
  int closeStars(int from, int to, int len) {
    var i = from;
    while (i < to) {
      if (skip[i] > 0) {
        i = skip[i];
        continue;
      }
      if (line[i] != '*') {
        i++;
        continue;
      }
      final n = math.min(run(i), to - i);
      final fits = len == 1 ? n == 1 || n >= 3 : n >= len;
      // A single star between digits is «times».
      final times =
          len == 1 && n == 1 && _digit(line, i - 1) && _digit(line, i + 1);
      if (fits && !times && i > from && !_space(line, i - 1)) {
        return i + n - len;
      }
      i += n;
    }
    return -1;
  }

  void scan(int from, int to) {
    var i = from;
    while (i < to) {
      if (skip[i] > 0) {
        i = skip[i];
        continue;
      }
      if (line[i] == '*') {
        final n = math.min(run(i), to - i);
        final len = n >= 3 ? 3 : n;
        final times = n == 1 && _digit(line, i - 1) && _digit(line, i + 1);
        if (n <= 3 && !times && !_space(line, i + len)) {
          final c = closeStars(i + len, to, len);
          if (c >= 0) {
            if (len == 3) {
              out
                ..add(
                  MarkPair(
                    MarkKind.bold,
                    at + i,
                    at + i + 2,
                    at + c + 1,
                    at + c + 3,
                  ),
                )
                ..add(
                  MarkPair(
                    MarkKind.italic,
                    at + i + 2,
                    at + i + 3,
                    at + c,
                    at + c + 1,
                  ),
                );
            } else {
              out.add(
                MarkPair(
                  len == 2 ? MarkKind.bold : MarkKind.italic,
                  at + i,
                  at + i + len,
                  at + c,
                  at + c + len,
                ),
              );
            }
            scan(i + len, c);
            i = c + len;
            continue;
          }
        }
        i += n;
        continue;
      }
      if (line.startsWith('==', i) && !line.startsWith('===', i)) {
        var open = i + 2;
        var color = 0;
        for (var k = 1; k < highSigns.length; k++) {
          if (line.startsWith(highSigns[k], open)) {
            color = k;
            open += highSigns[k].length;
          }
        }
        var c = line.indexOf('==', open);
        while (c >= 0 && c < line.length && skip[c] > 0) {
          c = line.indexOf('==', skip[c]);
        }
        if (c > open &&
            c + 2 <= to &&
            !_space(line, open) &&
            !_space(line, c - 1)) {
          out.add(
            MarkPair(
              MarkKind.high,
              at + i,
              at + open,
              at + c,
              at + c + 2,
              color,
            ),
          );
          scan(open, c);
          i = c + 2;
          continue;
        }
        i += 2;
        continue;
      }
      i++;
    }
  }

  scan(_headRe.matchAsPrefix(line)?.end ?? 0, line.length);
  return out;
}

/// All pairs of [text].
List<MarkPair> pairsOf(String text) {
  final out = <MarkPair>[];
  var at = 0;
  for (final l in text.split('\n')) {
    out.addAll(_pairs(l, at));
    at += l.length + 1;
  }
  return out;
}

/// [text] cut where its look changes, from the first letter to the last.
List<MarkPiece> piecesOf(String text) {
  final out = <MarkPiece>[];
  var from = 0; // plain lines go together
  var at = 0;
  for (final line in text.split('\n')) {
    final end = at + line.length;
    final pairs = _pairs(line, at);
    final head = _headRe.matchAsPrefix(line);
    if (pairs.isNotEmpty || head != null) {
      if (at > from) out.add(MarkPiece(from, at));
      final h = head?[1]!.length ?? 0;
      final body = at + (head?.end ?? 0);
      if (h > 0) out.add(MarkPiece(at, body, sign: true, head: h));
      final cuts = {
        body,
        end,
        for (final p in pairs) ...[p.start, p.open, p.close, p.end],
      }.toList()..sort();
      for (var i = 0; i + 1 < cuts.length; i++) {
        final a = cuts[i], b = cuts[i + 1];
        bool on(MarkKind k) =>
            pairs.any((p) => p.kind == k && p.open <= a && b <= p.close);
        final high = pairs
            .where(
              (p) => p.kind == MarkKind.high && p.open <= a && b <= p.close,
            )
            .firstOrNull;
        out.add(
          MarkPiece(
            a,
            b,
            bold: on(MarkKind.bold),
            italic: on(MarkKind.italic),
            high: high?.color,
            head: h,
            sign: pairs.any(
              (p) => p.start <= a && b <= p.open || p.close <= a && b <= p.end,
            ),
          ),
        );
      }
      from = end;
    }
    at = end + 1;
  }
  if (from < text.length) out.add(MarkPiece(from, text.length));
  return out;
}

/// [text] as it is read: without the signs.
String cleanMarks(String text) {
  if (!text.contains('*') && !text.contains('==') && !text.contains('# ')) {
    return text;
  }
  return [
    for (final p in piecesOf(text))
      if (!p.sign) text.substring(p.start, p.end),
  ].join();
}

typedef Marked = ({String text, int start, int end});

/// Puts [kind] on the chosen words or takes it off: the pair they are in goes
/// whole. With nothing chosen the word at the cursor is taken; between words
/// an empty pair waits for typing.
Marked toggleMark(
  String text,
  int start,
  int end,
  MarkKind kind, {
  int color = 0,
}) {
  final sign = switch (kind) {
    MarkKind.bold => '**',
    MarkKind.italic => '*',
    MarkKind.high => '==',
  };
  final open = kind == MarkKind.high ? '==${highSigns[color]}' : sign;
  if (start == end) {
    // Between the signs just put: they go.
    if (start >= open.length &&
        text.substring(0, start).endsWith(open) &&
        text.startsWith(sign, start) &&
        (kind != MarkKind.italic || !text.substring(0, start).endsWith('**'))) {
      return (
        text: text.replaceRange(start - open.length, start + sign.length, ''),
        start: start - open.length,
        end: start - open.length,
      );
    }
    while (start > 0 && !_space(text, start - 1)) {
      start--;
    }
    while (end < text.length && !_space(text, end)) {
      end++;
    }
    if (start == end) {
      return (
        text: text.replaceRange(start, start, '$open$sign'),
        start: start + open.length,
        end: start + open.length,
      );
    }
  }
  while (start < end && _space(text, start)) {
    start++;
  }
  while (end > start && _space(text, end - 1)) {
    end--;
  }
  if (start == end) return (text: text, start: start, end: end);

  final all = pairsOf(text).where((p) => p.kind == kind);
  final around = all.where((p) => p.start <= start && end <= p.end).firstOrNull;
  if (around != null) {
    final recolor = kind == MarkKind.high && around.color != color;
    var t = text;
    t = t.replaceRange(around.close, around.end, recolor ? sign : '');
    t = t.replaceRange(around.start, around.open, recolor ? open : '');
    final shift = (recolor ? open.length : 0) - (around.open - around.start);
    final words = around.close - around.open;
    final from = around.open + shift;
    int put(int x) =>
        (x.clamp(around.open, around.close) + shift).clamp(from, from + words);
    return (text: t, start: put(start), end: put(end));
  }

  // Signs of the same kind inside go, then every line gets its own pair.
  final cut = [
    for (final p in all)
      if (p.start < end && p.end > start) p,
  ];
  for (final p in cut) {
    if (p.start < start) start = p.start;
    if (p.end > end) end = p.end;
  }
  // Never between the halves of another pair: it is taken whole.
  for (final p in pairsOf(text)) {
    final crosses =
        p.kind != kind &&
        (p.start < start && p.end > start && p.end < end ||
            p.start > start && p.start < end && p.end > end);
    if (crosses) {
      if (p.start < start) start = p.start;
      if (p.end > end) end = p.end;
    }
  }
  final gone = [
    for (final p in cut) ...[(p.start, p.open), (p.close, p.end)],
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final b = StringBuffer();
  var at = start;
  for (final (from, to) in gone) {
    b.write(text.substring(at, from));
    at = to;
  }
  b.write(text.substring(at, end));
  final inside = [
    for (final l in b.toString().split('\n'))
      if (l.trim().isEmpty)
        l
      else
        () {
          final lead = (_headRe.matchAsPrefix(l)?.end ?? 0) == 0
              ? l.length - l.trimLeft().length
              : _headRe.matchAsPrefix(l)!.end;
          final tail = l.length - l.trimRight().length;
          return '${l.substring(0, lead)}$open'
              '${l.substring(lead, l.length - tail)}$sign'
              '${l.substring(l.length - tail)}';
        }(),
  ].join('\n');
  final one = !inside.contains('\n') && inside.startsWith(open);
  return (
    text: text.replaceRange(start, end, inside),
    start: start + (one ? open.length : 0),
    end: start + inside.length - (one ? sign.length : 0),
  );
}

/// The lines chosen become a heading, then a smaller one, then text again.
Marked toggleHead(String text, int start, int end) {
  final from = start == 0 ? 0 : text.lastIndexOf('\n', start - 1) + 1;
  var to = text.indexOf('\n', end);
  if (to < 0) to = text.length;
  final lines = text.substring(from, to).split('\n');
  final now = headOf(
    lines.firstWhere((l) => l.trim().isNotEmpty, orElse: () => ''),
  );
  final put = switch (now) {
    0 => '# ',
    1 => '## ',
    _ => '',
  };
  final empty = lines.every((l) => l.trim().isEmpty);
  final done = [
    for (final l in lines)
      if (l.trim().isEmpty && !empty)
        l
      else
        '$put${l.replaceFirst(_headRe, '')}',
  ].join('\n');
  final shift = done.split('\n').first.length - lines.first.length;
  return (
    text: text.replaceRange(from, to, done),
    start: math.max(from, start + shift),
    end: math.max(from, end + done.length - (to - from)),
  );
}

/// [text] for a story, which knows `*` and `**` but not the rest.
String marksForStory(String text) {
  final gone = [
    for (final p in pairsOf(text))
      if (p.kind == MarkKind.high) ...[(p.start, p.open), (p.close, p.end)],
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final b = StringBuffer();
  var at = 0;
  for (final (from, to) in gone) {
    b.write(text.substring(at, from));
    at = to;
  }
  b.write(text.substring(at));
  return b
      .toString()
      .split('\n')
      .map((l) => l.replaceFirst(_headRe, ''))
      .join('\n');
}
