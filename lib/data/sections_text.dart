/// Headings a description may have, and the section each goes to.
const _headings = {
  'внешность': 'Внешность',
  'внешний вид': 'Внешность',
  'характер': 'Характер',
  'личность': 'Характер',
  'личные качества': 'Характер',
  'история': 'История',
  'биография': 'История',
  'прошлое': 'История',
  'предыстория': 'История',
  'способности': 'Способности',
  'силы и способности': 'Способности',
  'способности и навыки': 'Способности',
  'навыки': 'Способности',
  'сила': 'Способности',
  'умения': 'Способности',
  'appearance': 'Внешность',
  'personality': 'Характер',
  'background': 'История',
  'history': 'История',
  'abilities': 'Способности',
  'powers and abilities': 'Способности',
};

/// A description cut by its own headings: a line that is just
/// «Характер» (or «Характер:» with the text after it). What comes before
/// the first heading is [intro]. Parts with the same section are joined.
({String intro, List<(String, String)> parts}) splitByHeadings(String text) {
  final intro = <String>[];
  final parts = <String, List<String>>{};
  String? cur;
  final re = RegExp(r'^\s*([А-Яа-яЁёA-Za-z ]{4,30}?)\s*(?:[:：.]\s*(.*))?$');
  for (final line in text.split('\n')) {
    final m = re.firstMatch(line);
    final key = m?.group(1)?.trim().toLowerCase();
    final section = key == null ? null : _headings[key];
    // «Характер: спокойный» with the text after it, or the heading alone.
    if (section != null && (m!.group(2) != null || line.trim().length <= 31)) {
      cur = section;
      final after = m.group(2)?.trim() ?? '';
      final list = parts.putIfAbsent(section, () => []);
      if (after.isNotEmpty) list.add(after);
      continue;
    }
    (cur == null ? intro : parts[cur]!).add(line);
  }
  String join(List<String> l) =>
      l.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  return (
    intro: join(intro),
    parts: [
      for (final e in parts.entries)
        if (join(e.value).isNotEmpty) (e.key, join(e.value)),
    ],
  );
}
