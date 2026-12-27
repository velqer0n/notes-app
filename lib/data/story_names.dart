/// Who a name in a story is: where it was met up to the place read, and the
/// notes about it.
library;

import 'models.dart';
import 'story.dart';
import 'vault.dart';

final _word = RegExp(r"\p{L}+(?:[-'’]\p{L}+)*", unicode: true);
final _ending = RegExp(
  r'(ами|ями|ого|его|ому|ему|ыми|ими|ой|ей|ом|ем|ам|ям|ах|ях|ою|ею|ов|ев|'
  r'ый|ий|ая|ое|а|я|у|ю|е|и|ы|о|й|ь)$',
);

/// A word without its case: «Рудеусом» and «Рудеуса» are one.
String nameStem(String word) {
  final w = word.toLowerCase().replaceAll('ё', 'е');
  final m = _ending.firstMatch(w);
  return m == null || m.start < 3 ? w : w.substring(0, m.start);
}

bool looksLikeName(String w) =>
    w.length > 1 && w[0] != w[0].toLowerCase() && w != w.toUpperCase();

/// Whether [word] is a name in this story: it stands with a capital inside
/// a sentence somewhere, not only at its beginning, or a note is called so.
bool isNameIn(Vault v, Node story, List<Section> parts, String word) {
  if (!looksLikeName(word)) return false;
  final stem = nameStem(word);
  for (final s in parts) {
    for (final m in _word.allMatches(s.text)) {
      if (!looksLikeName(m[0]!) || nameStem(m[0]!) != stem) continue;
      final before = s.text.substring(0, m.start).trimRight();
      if (before.isEmpty) continue;
      final c = before[before.length - 1];
      if (c == ',' || RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(c)) {
        // A new line is a new sentence whatever stood before it.
        if (!s.text.substring(before.length, m.start).contains('\n')) {
          return true;
        }
      }
    }
  }
  return notesOfName(v, story, word).isNotEmpty;
}

typedef Mention = ({int part, StoryItem item});

/// Paragraphs with [name], from the first one to the place read ([part],
/// [index]); what comes after is not told.
List<Mention> mentionsOf(
  List<Section> parts,
  String name, {
  required int part,
  required int index,
}) {
  final stem = nameStem(name);
  return [
    for (var p = 0; p <= part && p < parts.length; p++)
      for (final i in storyItems(parts[p], p))
        if ((p < part || i.index <= index) &&
            i.kind == ItemKind.text &&
            _word
                .allMatches(i.text)
                .any((m) => looksLikeName(m[0]!) && nameStem(m[0]!) == stem))
          (part: p, item: i),
  ];
}

/// Notes of characters and people by this [name]; those of the same title
/// or folder stand for all, when there are such.
List<Node> notesOfName(Vault v, Node story, String name) {
  final stem = nameStem(name);
  if (stem.length < 2) return const [];
  final all = [
    for (final n in v.allNotes())
      if ((n.data['template'] == 'character' || n.type == NodeType.person) &&
          _word.allMatches(n.displayTitle).any((m) => nameStem(m[0]!) == stem))
        n,
  ];
  final near = all
      .where(
        (n) =>
            n.data['sourceId'] == story.id ||
            story.data['sourceId'] != null &&
                n.data['sourceId'] == story.data['sourceId'] ||
            story.parentId != null && n.parentId == story.parentId,
      )
      .toList();
  return (near.isEmpty ? all : near).take(3).toList();
}
