import 'models.dart';

String _norm(String s) => s.toLowerCase().replaceAll('ё', 'е');

/// Words a person is called by: the whole name, each part of it (Ичиго,
/// Куросаки) and other names. Short words (2 letters) are left out.
List<String> _names(Node n) => {
  for (final full in [
    n.displayTitle,
    for (final a in (n.data['aliases'] as List?) ?? const []) '$a',
  ])
    for (final w in _norm(full).split(RegExp(r'[^a-zа-я0-9-]+')))
      if (w.length >= 3) w,
}.toList();

RegExp _wordRe(String w) {
  // Russian endings: «Рукия» → «Рукии», «Рукию»; a short name stays whole.
  final stem = w.length >= 5 ? w.substring(0, w.length - 1) : w;
  return RegExp(
    '(?<![a-zа-я0-9])${RegExp.escape(stem)}[a-zа-я]{0,3}(?![a-zа-я0-9])',
  );
}

/// Of [people], the ones [text] names, in the order they first come up.
/// Worked out each time it is shown: nothing is stored, so a person added
/// later is found in old text too.
List<Node> mentionedIn(String text, Iterable<Node> people) {
  final t = _norm(text);
  if (t.trim().isEmpty) return const [];
  final found = <(int, Node)>[];
  for (final p in people) {
    int? at;
    for (final w in _names(p)) {
      final m = _wordRe(w).firstMatch(t);
      if (m != null && (at == null || m.start < at)) at = m.start;
    }
    if (at != null) found.add((at, p));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final f in found) f.$2];
}
