import 'models.dart';
import 'orgs.dart';
import 'templates.dart';

/// Groups of notes for the kind chips of a folder, in this order.
const kindGroups = [
  'Папки',
  'Тайтлы',
  'Персонажи',
  'Организации',
  'Бои и события',
  'Техники',
  'Места',
  'Другое',
];

String kindGroupOf(Node n) {
  if (n.isFolder) return 'Папки';
  return switch (n.template?.id) {
    'title' => 'Тайтлы',
    'character' => 'Персонажи',
    'group' => 'Организации',
    'event' => 'Бои и события',
    'technique' => 'Техники',
    'location' || 'place' => 'Места',
    _ => 'Другое',
  };
}

/// One line of a kind chip's list: «Готей 13», «Женские», «Банкай».
class KindSub {
  /// `org:ID` or `field:KEY:VALUE`.
  final String id;
  final String label;

  /// Heading the line is listed under (Организации, Пол, Метки, Тип…).
  final String section;

  /// Nesting of organisations (отряд inside Готей 13).
  final int depth;
  final int count;
  const KindSub(this.id, this.label, this.section, this.depth, this.count);
}

/// What a kind's notes split into: organisations and their parts, gender
/// and marks for characters; the «Тип» field for the other kinds. Only
/// lines that some of [notes] fit; a split that leaves everyone in one
/// line says nothing and is left out.
List<KindSub> kindSubs(String kind, List<Node> notes, OrgIndex orgs) {
  final out = <KindSub>[];
  if (notes.isEmpty) return out;
  if (kind == 'Персонажи') {
    final groups = <String, Node>{};
    for (final n in notes) {
      for (final m in orgs.groupsOf(n)) {
        // The organisations above too: Готей 13 holds its отряды.
        Node? g = m.group;
        var guard = 0;
        while (g != null && guard++ < 20) {
          groups[g.id] = g;
          g = orgs.parentOf(g);
        }
      }
    }
    final ids = {for (final n in notes) n.id};
    for (final (g, depth) in orgs.flatten(groups.values.toList())) {
      final c = orgs.allMemberIds(g).intersection(ids).length;
      if (c > 0) {
        out.add(
          KindSub('org:${g.id}', g.displayTitle, 'Организации', depth, c),
        );
      }
    }
    final turn = notes.where((n) => isTurncoat(n, orgs)).length;
    if (turn > 0) {
      out.add(KindSub('turncoat', 'Сменили сторону', 'Сторона', 0, turn));
    }
    out.addAll(
      _field(notes, 'gender', 'Пол', const {
        'Мужской': 'Мужские',
        'Женский': 'Женские',
      }),
    );
    out.addAll(_field(notes, 'role', 'Роль'));
    out.addAll(_field(notes, 'traits', 'Метки'));
    return out;
  }
  if (const {
    'Бои и события',
    'Техники',
    'Организации',
    'Места',
  }.contains(kind)) {
    out.addAll(_field(notes, 'kind', 'Тип'));
  }
  if (kind == 'Техники') out.addAll(_field(notes, 'rank', 'Ранг'));
  return out;
}

List<KindSub> _field(
  List<Node> notes,
  String key,
  String section, [
  Map<String, String> names = const {},
]) {
  final counts = <String, int>{};
  for (final n in notes) {
    for (final v in _values(n, key)) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
  }
  // One value for all says nothing; a value nobody has is not listed.
  if (counts.length == 1 && counts.values.first == notes.length) return [];
  final keys = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return [
    for (final v in keys)
      KindSub('field:$key:$v', names[v] ?? v, section, 0, counts[v]!),
  ];
}

Iterable<String> _values(Node n, String key) {
  final f = n.template?.fields.where((f) => f.key == key).firstOrNull;
  if (f != null) return n.fieldValues(f);
  return const [];
}

/// Whether [n] is in the line [sub] of [kindSubs].
bool fitsKindSub(Node n, String sub, OrgIndex orgs) {
  if (sub == 'turncoat') return isTurncoat(n, orgs);
  if (sub.startsWith('org:')) {
    final g = orgs.group(sub.substring(4));
    return g != null && orgs.allMemberIds(g).contains(n.id);
  }
  if (sub.startsWith('field:')) {
    final rest = sub.substring(6);
    final i = rest.indexOf(':');
    if (i < 0) return false;
    return _values(n, rest.substring(0, i)).contains(rest.substring(i + 1));
  }
  return false;
}

/// Went over to the other side, or was never loyal (Базз-Би, Исида).
bool isTurncoat(Node n, OrgIndex orgs) =>
    orgs.groupsOf(n).any((m) => m.turncoat);

/// Which of [subs] are under another one, and which have some under them.
({Map<String, String> parent, Set<String> parents}) subTree(
  List<KindSub> subs,
) {
  final parent = <String, String>{};
  final way = <KindSub>[];
  for (final s in subs) {
    while (way.isNotEmpty &&
        (way.last.depth >= s.depth || way.last.section != s.section)) {
      way.removeLast();
    }
    if (way.isNotEmpty) parent[s.id] = way.last.id;
    way.add(s);
  }
  return (parent: parent, parents: parent.values.toSet());
}
