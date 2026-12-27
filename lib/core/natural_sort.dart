/// Human-friendly string comparison: case-insensitive, Cyrillic-aware
/// (ё sorts with е), and numbers compare by value ("2" < "10").
int naturalCompare(String a, String b) {
  final ta = _tokens(a);
  final tb = _tokens(b);
  final n = ta.length < tb.length ? ta.length : tb.length;
  for (var i = 0; i < n; i++) {
    final x = ta[i];
    final y = tb[i];
    final xNum = x is BigInt;
    final yNum = y is BigInt;
    int c;
    if (xNum && yNum) {
      c = x.compareTo(y);
    } else if (xNum) {
      c = -1; // numbers before letters
    } else if (yNum) {
      c = 1;
    } else {
      c = (x as String).compareTo(y as String);
    }
    if (c != 0) return c;
  }
  if (ta.length != tb.length) return ta.length.compareTo(tb.length);
  // Fully equal ignoring case: make the order stable and deterministic.
  return a.compareTo(b);
}

/// A sort asks for the same names over and over: thousands of files would
/// take a second without this.
final _known = <String, List<Object>>{};

List<Object> _tokens(String s) {
  if (_known[s] case final t?) return t;
  if (_known.length > 20000) _known.clear();
  return _known[s] = _split(s);
}

List<Object> _split(String s) {
  final out = <Object>[];
  final norm = s.trim().toLowerCase().replaceAll('ё', 'е');
  final re = RegExp(r'\d+|\D+');
  for (final m in re.allMatches(norm)) {
    final t = m.group(0)!;
    final first = t.codeUnitAt(0);
    if (first >= 0x30 && first <= 0x39) {
      out.add(BigInt.parse(t));
    } else {
      out.add(t);
    }
  }
  return out;
}
