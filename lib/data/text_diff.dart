/// What became of the text: lines gone, lines new, lines kept.
library;

enum Change { same, gone, added }

typedef DiffLine = (Change what, String text);

/// Compares two texts by lines. Beyond [cap] cells of the table (two long
/// stories changed from end to end) lines are only looked up in each other.
List<DiffLine> diffLines(String before, String after, {int cap = 4000000}) =>
    _diff(
      [for (final l in before.trimRight().split('\n')) l.trimRight()],
      [for (final l in after.trimRight().split('\n')) l.trimRight()],
      cap,
    );

/// The words of a changed line, spaces kept with the word before them.
List<DiffLine> diffWords(String before, String after) {
  List<String> cut(String s) => [
    for (final m in RegExp(r'\S+\s*|\s+').allMatches(s)) m[0]!,
  ];
  return _diff(cut(before), cut(after), 400000);
}

List<DiffLine> _diff(List<String> a, List<String> b, int cap) {
  var from = 0;
  while (from < a.length && from < b.length && a[from] == b[from]) {
    from++;
  }
  var ea = a.length, eb = b.length;
  while (ea > from && eb > from && a[ea - 1] == b[eb - 1]) {
    ea--;
    eb--;
  }
  final out = <DiffLine>[for (var i = 0; i < from; i++) (Change.same, a[i])];
  final n = ea - from, m = eb - from;
  if (n * m > cap) {
    final had = a.sublist(from, ea).toSet(), has = b.sublist(from, eb).toSet();
    out
      ..addAll([
        for (final l in a.sublist(from, ea))
          if (!has.contains(l)) (Change.gone, l),
      ])
      ..addAll([
        for (final l in b.sublist(from, eb))
          (had.contains(l) ? Change.same : Change.added, l),
      ]);
  } else {
    // Longest common run, from the end.
    final w = m + 1;
    final t = List.filled((n + 1) * w, 0);
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        t[i * w + j] = a[from + i] == b[from + j]
            ? t[(i + 1) * w + j + 1] + 1
            : t[(i + 1) * w + j] >= t[i * w + j + 1]
            ? t[(i + 1) * w + j]
            : t[i * w + j + 1];
      }
    }
    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[from + i] == b[from + j]) {
        out.add((Change.same, a[from + i]));
        i++;
        j++;
      } else if (i < n && (j == m || t[(i + 1) * w + j] >= t[i * w + j + 1])) {
        out.add((Change.gone, a[from + i++]));
      } else {
        out.add((Change.added, b[from + j++]));
      }
    }
  }
  return out..addAll([for (var i = ea; i < a.length; i++) (Change.same, a[i])]);
}
