/// Where to cut a long text that has no «Глава 1» in it.
library;

import 'story.dart';

/// One way to cut a text, and what comes of it.
class BookCut {
  final String name, about;
  final List<FoundPart> parts;
  const BookCut(this.name, this.about, this.parts);
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _number = RegExp(r'^[-–—\s]*(\d{1,3}|[IVXLC]{1,7})[-–—.\s]*$');
final _stars = RegExp(r'^\s*(?:[*⁂•~#=_—–-]\s*){1,}$');

int _roman(String s) {
  const by = {'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100};
  var n = 0;
  for (var i = 0; i < s.length; i++) {
    final v = by[s[i]]!;
    n += i + 1 < s.length && by[s[i + 1]]! > v ? -v : v;
  }
  return n;
}

/// The ways that suit [text], the surest first. By size there is always one,
/// when the text is long enough for two parts.
List<BookCut> bookCuts(String text, {int size = 3000}) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final out = <BookCut>[];
  final heads = findParts(text);
  if (heads.length > 1) {
    out.add(BookCut('По заголовкам', '«Глава 1», «Часть 2», «Пролог»', heads));
  }
  // Numbers alone on a line, going one after another: page numbers of a
  // scanned book go so too, but with next to nothing between them.
  final numbers = <int>[];
  var next = 1;
  for (final (i, l) in lines.indexed) {
    final m = _number.firstMatch(l.trim());
    if (m == null) continue;
    final n = int.tryParse(m[1]!) ?? _roman(m[1]!);
    if (n != next) continue;
    numbers.add(i);
    next++;
  }
  if (numbers.length >= 2) {
    final l = _at(lines, numbers, (i) => 'Глава ${_plainNumber(lines[i])}');
    if (_long(l, 500)) out.add(BookCut('По номерам', '1, 2, 3… на строке', l));
  }
  // Names in capitals or in bold, standing alone between empty lines.
  final names = [
    for (final (i, l) in lines.indexed)
      if (_isName(lines, i, l.trim())) i,
  ];
  if (names.length >= 2) {
    final l = _at(lines, names, (i) => lines[i].replaceAll('*', '').trim());
    if (_long(l, 300)) {
      out.add(BookCut('По названиям', 'Строки ЗАГЛАВНЫМИ или жирным', l));
    }
  }
  final stars = [
    for (final (i, l) in lines.indexed)
      if (l.trim().isNotEmpty && l.trim().length < 20 && _stars.hasMatch(l)) i,
  ];
  if (stars.isNotEmpty) {
    final l = _gather(_at(lines, stars, (_) => ''), size ~/ 2);
    if (l.length > 1) {
      out.add(BookCut('По звёздочкам', '* * *, короткие куски вместе', l));
    }
  }
  final even = _even(lines, size);
  if (even.length > 1) {
    out.add(BookCut('Поровну', 'Примерно по ${wordsLabel(size)}', even));
  }
  return out;
}

String _plainNumber(String l) => _number.firstMatch(l.trim())![1]!;

bool _isName(List<String> lines, int i, String l) {
  final bold = l.startsWith('**') && l.endsWith('**') && l.length > 4;
  final t = l.replaceAll('*', '').trim();
  if (t.length < 3 || t.length > 80) return false;
  if (_letter.allMatches(t).length < 3) return false;
  if (!bold && (t != t.toUpperCase() || t == t.toLowerCase())) return false;
  // Someone who cries out is not a name of a chapter.
  if (RegExp(r'^[—–«"-]|[!?,;:]$').hasMatch(t)) return false;
  bool blank(int k) => k < 0 || k >= lines.length || lines[k].trim().isEmpty;
  return blank(i - 1) && blank(i + 1);
}

/// Cut before each line of [at], which becomes the name of its part.
List<FoundPart> _at(
  List<String> lines,
  List<int> at,
  String Function(int line) name,
) => [
  if (lines.take(at.first).any((l) => l.trim().isNotEmpty))
    FoundPart('', lines.take(at.first).join('\n').trim()),
  for (final (k, i) in at.indexed)
    FoundPart(
      name(i),
      lines
          .sublist(i + 1, k + 1 < at.length ? at[k + 1] : lines.length)
          .join('\n')
          .trim(),
      line: lines[i].trim(),
    ),
];

/// Whether most parts have more than [words] in them.
bool _long(List<FoundPart> l, int words) {
  if (l.length < 2) return false;
  final sizes = [for (final p in l) countWords(p.text)]..sort();
  return sizes[sizes.length ~/ 2] >= words;
}

/// Short ones joined until each has [words].
List<FoundPart> _gather(List<FoundPart> l, int words) {
  final out = <FoundPart>[];
  var size = 0;
  for (final p in l) {
    if (out.isEmpty || size >= words) {
      out.add(p);
      size = 0;
    } else {
      final a = out.removeLast();
      out.add(
        FoundPart(
          a.title,
          [a.text, p.line, p.text].where((t) => t.isNotEmpty).join('\n\n'),
          line: a.line,
        ),
      );
    }
    size += countWords(p.text);
  }
  if (out.length > 1 && size < words ~/ 3) {
    final z = out.removeLast(), a = out.removeLast();
    out.add(
      FoundPart(
        a.title,
        [a.text, z.line, z.text].where((t) => t.isNotEmpty).join('\n\n'),
        line: a.line,
      ),
    );
  }
  return out;
}

/// By [size] words, at the ends of paragraphs.
List<FoundPart> _even(List<String> lines, int size) {
  final counts = [for (final l in lines) countWords(l)];
  final all = counts.fold(0, (a, b) => a + b);
  final parts = (all / size).round();
  if (parts < 2) return const [];
  final each = all / parts;
  final out = <FoundPart>[];
  var from = 0, sum = 0;
  for (var i = 0; i < lines.length; i++) {
    sum += counts[i];
    final last = i + 1 == lines.length;
    if (!last && (sum < each * (out.length + 1) || out.length + 1 == parts)) {
      continue;
    }
    out.add(FoundPart('', lines.sublist(from, i + 1).join('\n').trim()));
    from = i + 1;
  }
  return out;
}
