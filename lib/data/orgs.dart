import 'models.dart';
import 'relations.dart';

/// Someone in an organisation: the role there, leader or not, in the past
/// or now, and the stored relation (to change or remove it).
class Membership {
  final Node member;
  final Node group;
  String role;
  bool leader;
  bool former;
  final String ownerId;
  final String relationId;

  /// «серии 1–20»; '' / `switched` / `feigned` (see loyaltyLabels).
  String period;
  String loyalty;
  Membership({
    this.period = '',
    this.loyalty = '',
    required this.member,
    required this.group,
    required this.role,
    required this.leader,
    required this.former,
    required this.ownerId,
    required this.relationId,
  });

  /// "капитан", "лидер", "бывш. участник"…
  String get label {
    var r = role.isNotEmpty ? role : (leader ? 'лидер' : '');
    if (former) r = r.isEmpty ? 'бывш.' : 'бывш. $r';
    return [
      r,
      period,
      loyaltyLabels[loyalty] ?? '',
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  bool get turncoat => loyalty.isNotEmpty;
}

final _top = RegExp(
  r'капитан|глав|лидер|председат|президент|командир|каге|хокаге|казекаге|'
  r'король|королев|император|босс|основател|генерал|директор|предводител',
);
final _second = RegExp(
  r'вице|заместит|лейтенант|секретар|казначе|советник|правая рука',
);
final _number = RegExp(r'(\d+)');

/// Order inside an organisation: leaders, heads (капитан, председатель),
/// deputies (лейтенант, вице-…), numbered officers (3-й, 5-й), other
/// roles, no role; those in the past after everyone.
double rankOf(Membership m) =>
    rankOfRole(m.role, leader: m.leader, former: m.former);

double rankOfRole(String role, {bool leader = false, bool former = false}) {
  final r = role.toLowerCase();
  double v;
  if (leader) {
    v = 0;
  } else if (_top.hasMatch(r) && !_second.hasMatch(r)) {
    v = 1;
  } else if (_second.hasMatch(r)) {
    v = 2;
  } else if (r.contains('офицер') || _number.hasMatch(r)) {
    final n = int.tryParse(_number.firstMatch(r)?.group(1) ?? '') ?? 50;
    v = 3 + n.clamp(0, 99) / 100;
  } else if (r.isNotEmpty) {
    v = 4;
  } else {
    v = 5;
  }
  return former ? v + 10 : v;
}

/// Who is where: built once from every note's relations (member / hasMember
/// / leader / leads and partOf / subOrg), whichever side they were added on.
class OrgIndex {
  final Map<String, Node> _groups = {};
  final Map<String, Map<String, Membership>> _byGroup = {};
  final Map<String, Map<String, Membership>> _byMember = {};
  final Map<String, Set<String>> _children = {};
  final Map<String, String> _parent = {};

  OrgIndex(Iterable<Node> notes) {
    final byId = {for (final n in notes) n.id: n};
    bool isGroup(Node n) => n.data['template'] == 'group';
    void member(
      Node m,
      Node g,
      Relation r,
      String ownerId, {
      required bool leader,
    }) {
      if (m.id == g.id) return;
      _groups[g.id] = g;
      final have = _byGroup.putIfAbsent(g.id, () => {})[m.id];
      if (have != null) {
        // The same person twice (member and leader): one line.
        if (leader) have.leader = true;
        if (have.role.isEmpty) have.role = r.role;
        if (have.period.isEmpty) have.period = r.period;
        if (have.loyalty.isEmpty) have.loyalty = r.loyalty;
        have.former = have.former && r.former;
        return;
      }
      final x = Membership(
        member: m,
        group: g,
        role: r.role,
        period: r.period,
        loyalty: r.loyalty,
        leader: leader,
        former: r.former,
        ownerId: ownerId,
        relationId: r.id,
      );
      _byGroup[g.id]![m.id] = x;
      _byMember.putIfAbsent(m.id, () => {})[g.id] = x;
    }

    void sub(Node child, Node parent) {
      if (child.id == parent.id || _parent.containsKey(child.id)) return;
      // No loops: a parent can't be inside its own child.
      var p = parent.id;
      for (var i = 0; i < 50; i++) {
        if (p == child.id) return;
        final up = _parent[p];
        if (up == null) break;
        p = up;
      }
      _groups[child.id] = child;
      _groups[parent.id] = parent;
      _parent[child.id] = parent.id;
      _children.putIfAbsent(parent.id, () => {}).add(child.id);
    }

    for (final o in byId.values) {
      if (isGroup(o)) _groups[o.id] = o;
      final raw = o.data['relations'];
      if (raw is! List || raw.isEmpty) continue;
      for (final r in o.relations) {
        final t = byId[r.targetId];
        if (t == null) continue;
        switch (r.type) {
          case 'member':
            member(o, t, r, o.id, leader: false);
          case 'hasMember':
            member(t, o, r, o.id, leader: false);
          case 'leader':
            member(t, o, r, o.id, leader: true);
          case 'leads':
            member(o, t, r, o.id, leader: true);
          case 'partOf':
            sub(o, t);
          case 'subOrg':
            sub(t, o);
        }
      }
    }
  }

  Node? group(String id) => _groups[id];

  /// The organisation [g] is part of, if any.
  Node? parentOf(Node g) => _groups[_parent[g.id]];

  /// Its subdivisions, by name.
  List<Node> childrenOf(Node g) {
    final l = [
      for (final id in _children[g.id] ?? const <String>{}) ?_groups[id],
    ];
    l.sort(_byName);
    return l;
  }

  /// "Готей 13 › 11 отряд".
  String pathOf(Node g) {
    final names = <String>[g.displayTitle];
    var p = _parent[g.id];
    for (var i = 0; p != null && i < 20; i++) {
      names.insert(0, _groups[p]?.displayTitle ?? '');
      p = _parent[p];
    }
    return names.join(' › ');
  }

  /// Its own members (not of its subdivisions), by rank.
  List<Membership> membersOf(Node g) {
    final l = (_byGroup[g.id]?.values ?? const <Membership>[]).toList();
    l.sort((a, b) {
      final d = rankOf(a).compareTo(rankOf(b));
      return d != 0 ? d : _byName(a.member, b.member);
    });
    return l;
  }

  /// Everyone in it and in its subdivisions, each once.
  Set<String> allMemberIds(Node g, {bool withFormer = true}) {
    final out = <String>{};
    void walk(String id, int depth) {
      if (depth > 20) return;
      for (final m in _byGroup[id]?.values ?? const <Membership>[]) {
        if (withFormer || !m.former) out.add(m.member.id);
      }
      for (final c in _children[id] ?? const <String>{}) {
        walk(c, depth + 1);
      }
    }

    walk(g.id, 0);
    return out;
  }

  /// The organisations [n] is in.
  List<Membership> groupsOf(Node n) {
    final l = (_byMember[n.id]?.values ?? const <Membership>[]).toList();
    l.sort((a, b) => _byName(a.group, b.group));
    return l;
  }

  bool inAny(Node n) => _byMember[n.id]?.isNotEmpty ?? false;

  /// The organisations of a work: those made for it ([own]) and those its
  /// [characters] are in, with their parents and subdivisions.
  List<Node> groupsOfWork(Iterable<Node> own, Iterable<Node> characters) {
    final ids = <String>{for (final g in own) g.id};
    for (final c in characters) {
      ids.addAll(_byMember[c.id]?.keys ?? const <String>[]);
    }
    // Up to the top, then everything under.
    for (final id in [...ids]) {
      var p = _parent[id];
      for (var i = 0; p != null && i < 20; i++) {
        ids.add(p);
        p = _parent[p];
      }
    }
    void down(String id, int depth) {
      if (depth > 20) return;
      for (final c in _children[id] ?? const <String>{}) {
        if (ids.add(c)) down(c, depth + 1);
      }
    }

    for (final id in [...ids]) {
      down(id, 0);
    }
    return [for (final id in ids) ?_groups[id]];
  }

  /// Of [groups], the ones not inside another of them: the tree's top.
  List<Node> tops(List<Node> groups) {
    final ids = {for (final g in groups) g.id};
    final l = [
      for (final g in groups)
        if (!ids.contains(_parent[g.id])) g,
    ];
    l.sort(_byName);
    return l;
  }

  /// [groups] as a tree, depth first: (organisation, depth).
  List<(Node, int)> flatten(List<Node> groups) {
    final ids = {for (final g in groups) g.id};
    final out = <(Node, int)>[];
    void walk(Node g, int depth) {
      if (depth > 20) return;
      out.add((g, depth));
      for (final c in childrenOf(g)) {
        if (ids.contains(c.id)) walk(c, depth + 1);
      }
    }

    for (final t in tops(groups)) {
      walk(t, 0);
    }
    return out;
  }
}

int _byName(Node a, Node b) =>
    _natural(a.displayTitle.toLowerCase(), b.displayTitle.toLowerCase());

/// "2 отряд" before "11 отряд".
int _natural(String a, String b) {
  final na = _number.firstMatch(a), nb = _number.firstMatch(b);
  if (na != null && nb != null && na.start == nb.start) {
    final pa = a.substring(0, na.start), pb = b.substring(0, nb.start);
    if (pa == pb) {
      final d = BigInt.parse(na.group(1)!)
          .compareTo(BigInt.parse(nb.group(1)!));
      if (d != 0) return d;
    }
  }
  return a.compareTo(b);
}

// ------------------------------------------------------------ suggestions

String _norm(String s) => s.toLowerCase().replaceAll('ё', 'е');

/// Words of a name that must all be found: numbers whole, words by their
/// first five letters ("студенческий совет" → "студе", "совет").
List<String> _keys(String name) => [
  for (final w in _norm(name).split(RegExp(r'[^a-zа-я0-9]+')))
    if (RegExp(r'^\d+$').hasMatch(w))
      w
    else if (w.length >= 3)
      w.substring(0, w.length > 5 ? 5 : w.length),
];

bool _mentions(String text, List<String> keys) {
  if (keys.isEmpty) return false;
  // All the words close together (within ~40 letters of the first one).
  final first = keys.first;
  final re = RegExp(
    RegExp(r'^\d+$').hasMatch(first)
        ? '(?<![0-9])${RegExp.escape(first)}(?![0-9])'
        : '(?<![a-zа-я])${RegExp.escape(first)}',
  );
  for (final m in re.allMatches(text)) {
    final a = (m.start - 40).clamp(0, text.length);
    final b = (m.end + 40).clamp(0, text.length);
    final window = text.substring(a, b);
    if (keys.skip(1).every((k) {
      if (RegExp(r'^\d+$').hasMatch(k)) {
        return RegExp('(?<![0-9])$k(?![0-9])').hasMatch(window);
      }
      return RegExp('(?<![a-zа-я])${RegExp.escape(k)}').hasMatch(window);
    })) {
      return true;
    }
  }
  return false;
}

/// Organisations the text about [n] names ("капитан 11-го отряда",
/// "член студенческого совета"), the most precise ones: not "Готей 13"
/// when "11 отряд" inside it is named too. Not those it is already in.
List<Node> suggestGroups(Node n, List<Node> groups, OrgIndex index) {
  final text = _norm([n.text, for (final s in n.sections) s.text].join('\n'));
  if (text.trim().isEmpty) return const [];
  // Already in it, or inside one of its subdivisions.
  final have = <String>{};
  for (final m in index.groupsOf(n)) {
    Node? p = m.group;
    for (var i = 0; p != null && i < 20; i++) {
      have.add(p.id);
      p = index.parentOf(p);
    }
  }
  final hits = <Node>[];
  for (final g in groups) {
    if (have.contains(g.id)) continue;
    final names = [
      g.displayTitle,
      for (final a in (g.data['aliases'] as List?) ?? const []) '$a',
    ];
    if (names.any((x) => _mentions(text, _keys(x)))) hits.add(g);
  }
  // Keep the deepest: drop a hit that is a parent of another hit.
  return [
    for (final g in hits)
      if (!hits.any((o) {
        var p = index.parentOf(o);
        for (var i = 0; p != null && i < 20; i++) {
          if (p.id == g.id) return true;
          p = index.parentOf(p);
        }
        return false;
      }))
        g,
  ];
}
